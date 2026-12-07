use iroh::{EndpointId, endpoint::Connection};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
    },
    time::Duration,
};
use tokio::{
    sync::{mpsc, watch},
    time::{Instant, interval},
};
use yrs::{ReadTxn, StickyIndex, TextRef, Transact};

const HEARTBEAT: Duration = Duration::from_secs(2);
const EXPIRES_AFTER: Duration = Duration::from_secs(8);
const MAX_PACKET_BYTES: usize = 1200;

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct Cursor {
    pub note: String,
    pub ends: [StickyIndex; 2],
}

impl Cursor {
    pub fn resolve(&self, book: &crate::book::Book) -> Option<[usize; 2]> {
        let txn = book.doc.transact();
        let body = txn.get_text(format!("body/{}", self.note))?;
        let [a, b] = self.ends.each_ref().map(|anchor| {
            let offset = anchor.get_offset(&txn)?;
            (TextRef::from(offset.branch) == body).then_some(offset.index as usize)
        });
        Some([a?, b?])
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct Location {
    pub name: String,
    pub cursor: Option<Cursor>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Packet {
    session: u64,
    revision: u64,
    location: Location,
}

#[derive(Default)]
struct Remote {
    session: Option<u64>,
    newest_link: u64,
    revision: u64,
    links: BTreeSet<u64>,
    location: Option<Location>,
}

impl Remote {
    fn update(&mut self, link: u64, packet: Packet) -> bool {
        if self.session != Some(packet.session) {
            if link < self.newest_link {
                return false;
            }
            self.links.clear();
            self.session = Some(packet.session);
            self.revision = 0;
        }
        self.newest_link = self.newest_link.max(link);
        self.links.insert(link);
        if packet.revision < self.revision {
            return false;
        }
        self.revision = packet.revision;
        if self.location.as_ref() == Some(&packet.location) {
            return false;
        }
        self.location = Some(packet.location);
        true
    }

    fn remove(&mut self, link: u64) -> bool {
        self.links.remove(&link) && self.links.is_empty() && self.location.take().is_some()
    }
}

#[derive(Clone)]
pub struct Presence {
    local: watch::Sender<Packet>,
    remote: Arc<Mutex<BTreeMap<EndpointId, Remote>>>,
    next_link: Arc<AtomicU64>,
    wake: mpsc::Sender<()>,
}

impl Presence {
    pub fn new(wake: mpsc::Sender<()>) -> Self {
        let name = gethostname::gethostname()
            .to_string_lossy()
            .trim_end_matches(".local")
            .chars()
            .filter(|ch| !ch.is_control())
            .take(48)
            .collect::<String>();
        let packet = Packet {
            session: rand::random(),
            revision: 0,
            location: Location {
                name: if name.trim().is_empty() {
                    "Desktop".into()
                } else {
                    name
                },
                cursor: None,
            },
        };
        Self {
            local: watch::channel(packet).0,
            remote: Default::default(),
            next_link: Default::default(),
            wake,
        }
    }

    pub fn publish(&self, cursor: Option<Cursor>) {
        self.local.send_if_modified(|packet| {
            if packet.location.cursor == cursor {
                return false;
            }
            packet.location.cursor = cursor;
            packet.revision += 1;
            true
        });
    }

    pub fn peers(&self) -> BTreeMap<EndpointId, Location> {
        let remote = self.remote.lock().unwrap_or_else(|e| e.into_inner());
        remote
            .iter()
            .filter_map(|(&id, peer)| Some((id, peer.location.clone()?)))
            .collect()
    }

    fn store(&self, peer: EndpointId, link: u64, packet: Option<Packet>) {
        let mut remote = self.remote.lock().unwrap_or_else(|e| e.into_inner());
        let changed = match packet {
            Some(packet) => remote.entry(peer).or_default().update(link, packet),
            None => remote
                .get_mut(&peer)
                .is_some_and(|remote| remote.remove(link)),
        };
        if changed {
            let _ = self.wake.try_send(());
        }
    }

    pub fn open_link(&self) -> u64 {
        self.next_link.fetch_add(1, Ordering::Relaxed)
    }

    pub async fn exchange(&self, conn: &Connection, link: u64) {
        let peer = conn.remote_id();
        let mut local = self.local.subscribe();
        let mut heartbeat = interval(HEARTBEAT);
        heartbeat.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut last_revision = None;
        let mut last_seen = None;
        loop {
            tokio::select! {
                _ = heartbeat.tick() => {
                    if last_seen.is_some_and(|seen: Instant| seen.elapsed() >= EXPIRES_AFTER) {
                        self.store(peer, link, None);
                        last_seen = None;
                    }
                }
                change = local.changed() => {
                    if change.is_err() { break; }
                }
                data = conn.read_datagram() => {
                    let Ok(data) = data else { break };
                    if data.len() > MAX_PACKET_BYTES { continue; }
                    let Ok(packet) = serde_json::from_slice::<Packet>(&data) else { continue };
                    if last_revision.is_some_and(|rev| packet.revision < rev) { continue; }
                    if last_revision != Some(packet.revision) || last_seen.is_none() {
                        last_revision = Some(packet.revision);
                        self.store(peer, link, Some(packet));
                    }
                    last_seen = Some(Instant::now());
                    continue;
                }
            }
            if let Ok(bytes) = serde_json::to_vec(&*local.borrow_and_update()) {
                let _ = conn.send_datagram(bytes.into());
            }
        }
    }

    pub fn disconnect(&self, conn: &Connection, link: u64) {
        self.store(conn.remote_id(), link, None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stale_cursors_do_not_reappear_after_a_link_closes_or_a_peer_restarts() {
        let packet = |session, revision, name: &str| Packet {
            session,
            revision,
            location: Location {
                name: name.into(),
                cursor: None,
            },
        };
        let mut remote = Remote::default();
        assert!(remote.update(1, packet(10, 1, "first")));
        assert!(remote.update(2, packet(10, 2, "second")));
        assert!(!remote.remove(2));
        assert!(!remote.update(1, packet(10, 1, "first")));
        assert_eq!(remote.location.as_ref().unwrap().name, "second");
        assert!(remote.update(3, packet(11, 0, "restarted")));
        assert!(!remote.update(1, packet(10, 8, "old process")));
        assert!(!remote.remove(1));
        assert!(remote.remove(3));
        assert!(remote.location.is_none());
    }
}
