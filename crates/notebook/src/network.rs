use crate::presence::Presence;
use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use iroh::{
    Endpoint, EndpointAddr, EndpointId, SecretKey,
    endpoint::{Connection, presets},
};
use rusqlite::{Connection as Db, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::{
    collections::{HashMap, HashSet},
    path::PathBuf,
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
        mpsc,
    },
    time::{Duration, Instant},
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    sync::{broadcast, mpsc as channel, oneshot},
    time::timeout,
};
use yrs::{
    Doc, ReadTxn, StateVector, Transact,
    updates::{decoder::Decode, encoder::Encode},
};

const ALPN: &[u8] = b"1md/notebook/1";
const LIMIT: usize = 64 * 1024 * 1024;

#[derive(Serialize, Deserialize)]
struct Invite {
    address: EndpointAddr,
    token: [u8; 32],
}
pub enum Command {
    Invite,
    Join(String),
}
pub enum Event {
    Invitation(String),
    Status(String),
    Update(Vec<u8>, oneshot::Sender<()>),
    Synced(u64),
}
pub struct Network {
    pub commands: channel::UnboundedSender<Command>,
    pub events: mpsc::Receiver<Event>,
    pub changes: Changes,
    pub presence: Presence,
}
#[derive(Clone)]
pub struct Changes {
    revision: Arc<AtomicU64>,
    tx: broadcast::Sender<(u64, Arc<Vec<u8>>)>,
}
impl Changes {
    pub fn publish(&self, bytes: Vec<u8>) {
        let revision = self.revision.fetch_add(1, Ordering::SeqCst) + 1;
        let _ = self.tx.send((revision, Arc::new(bytes)));
    }
    pub fn revision(&self) -> u64 {
        self.revision.load(Ordering::SeqCst)
    }
}
#[derive(Clone)]
struct Notify {
    tx: mpsc::SyncSender<Event>,
    wake: channel::Sender<()>,
}
impl Notify {
    fn send(&self, e: Event) -> Result<()> {
        self.tx
            .try_send(e)
            .map_err(|_| anyhow::anyhow!("Notebook busy"))?;
        let _ = self.wake.try_send(());
        Ok(())
    }
}

impl Network {
    pub fn start(dir: PathBuf, doc: Doc, wake: channel::Sender<()>) -> Self {
        let (commands, rx) = channel::unbounded_channel();
        let (tx, events) = mpsc::sync_channel(256);
        let presence = Presence::new(wake.clone());
        let session_presence = presence.clone();
        let notify = Notify { tx, wake };
        let changes = Changes {
            tx: broadcast::channel(256).0,
            revision: Default::default(),
        };
        let outgoing = changes.clone();
        std::thread::spawn(move || {
            let run = || -> Result<()> {
                let rt = tokio::runtime::Builder::new_multi_thread()
                    .worker_threads(2)
                    .enable_all()
                    .build()?;
                rt.block_on(run_network(
                    dir,
                    doc,
                    rx,
                    outgoing,
                    notify.clone(),
                    session_presence,
                ))
            };
            if let Err(e) = run() {
                let _ = notify.send(Event::Status(format!("Sync unavailable · {e}")));
            }
        });
        Self {
            presence,
            commands,
            events,
            changes,
        }
    }
}

struct Trust {
    db: Db,
    invitation: Option<([u8; 32], Instant)>,
    connected: HashMap<EndpointId, usize>,
}
impl Trust {
    fn open(dir: PathBuf) -> Result<(Self, SecretKey)> {
        let db = Db::open(dir.join("devices.sqlite"))?;
        db.execute_batch(
            "CREATE TABLE IF NOT EXISTS identity (key BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS peers (id TEXT PRIMARY KEY, address TEXT NOT NULL);",
        )?;
        let bytes: Option<[u8; 32]> = db
            .query_row("SELECT key FROM identity", [], |r| r.get(0))
            .optional()?;
        let key = if let Some(b) = bytes {
            SecretKey::from_bytes(&b)
        } else {
            let k = SecretKey::generate();
            db.execute("INSERT INTO identity VALUES (?)", [k.to_bytes()])?;
            k
        };
        Ok((
            Self {
                db,
                invitation: None,
                connected: HashMap::new(),
            },
            key,
        ))
    }
    fn remember(&self, addr: &EndpointAddr) -> Result<()> {
        self.db.execute(
            "INSERT OR REPLACE INTO peers VALUES (?1,?2)",
            (addr.id.to_string(), serde_json::to_string(addr)?),
        )?;
        Ok(())
    }
    fn known(&self, id: EndpointId) -> Result<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS(SELECT 1 FROM peers WHERE id=?)",
            [id.to_string()],
            |r| r.get(0),
        )?)
    }
    fn peers(&self) -> Result<Vec<EndpointAddr>> {
        let mut stmt = self.db.prepare("SELECT address FROM peers")?;
        stmt.query_map([], |r| r.get::<_, String>(0))?
            .map(|row| Ok(serde_json::from_str(&row?)?))
            .collect()
    }
}

#[derive(Clone)]
struct Session {
    ep: Endpoint,
    doc: Doc,
    trust: Arc<Mutex<Trust>>,
    changes: Changes,
    notify: Notify,
    presence: Presence,
}
impl Session {
    fn trust(&self) -> std::sync::MutexGuard<'_, Trust> {
        self.trust.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn invite(&self) -> Result<()> {
        let token = rand::random();
        self.trust().invitation = Some((token, Instant::now()));
        let bytes = serde_json::to_vec(&Invite {
            address: self.ep.addr(),
            token,
        })?;
        self.notify.send(Event::Invitation(format!(
            "1md-{}",
            URL_SAFE_NO_PAD.encode(bytes)
        )))
    }

    async fn join(&self, value: String) -> Result<()> {
        let code = value
            .trim()
            .strip_prefix("1md-")
            .context("Invalid invitation")?;
        ensure!(code.len() <= 16384, "Invalid invitation");
        let invite: Invite = serde_json::from_slice(&URL_SAFE_NO_PAD.decode(code)?)?;
        self.dial(invite.address, Some(invite.token)).await
    }

    async fn dial(&self, addr: EndpointAddr, token: Option<[u8; 32]>) -> Result<()> {
        ensure!(
            addr.id != self.ep.id(),
            "This invitation belongs to this device"
        );
        let conn = timeout(Duration::from_secs(12), self.ep.connect(addr.clone(), ALPN)).await??;
        let (mut send, mut recv) = conn.open_bi().await?;
        let hello = serde_json::to_vec(&(self.ep.addr(), token))?;
        write(&mut send, &hello).await?;
        ensure!(
            timeout(Duration::from_secs(10), recv.read_u8()).await?? == 1,
            "Pairing declined"
        );
        self.trust().remember(&addr)?;
        self.sync(conn, send, recv).await
    }
    async fn accept(&self, conn: Connection) -> Result<()> {
        let (mut send, mut recv) = timeout(Duration::from_secs(10), conn.accept_bi()).await??;
        let hello = timeout(Duration::from_secs(10), read(&mut recv, 8192)).await??;
        let (addr, token): (EndpointAddr, Option<[u8; 32]>) = serde_json::from_slice(&hello)?;
        ensure!(addr.id == conn.remote_id(), "Identity mismatch");
        {
            let mut trust = self.trust();
            if !trust.known(addr.id)? {
                ensure!(
                    trust.invitation.is_some_and(
                        |(v, t)| Some(v) == token && t.elapsed() < Duration::from_secs(300)
                    ),
                    "Invitation expired"
                );
                trust.remember(&addr)?;
                trust.invitation = None;
            }
        }
        send.write_u8(1).await?;
        self.sync(conn, send, recv).await
    }
    async fn sync(
        &self,
        conn: Connection,
        mut send: iroh::endpoint::SendStream,
        mut recv: iroh::endpoint::RecvStream,
    ) -> Result<()> {
        let id = conn.remote_id();
        let link = self.presence.open_link();
        *self.trust().connected.entry(id).or_default() += 1;
        let result: Result<()> = async {
            let mut updates = self.changes.tx.subscribe();
            let vector = self.doc.transact().state_vector().encode_v1();
            write(&mut send, &vector).await?;
            let other = StateVector::decode_v1(&read(&mut recv, LIMIT).await?)?;
            let revision = self.changes.revision();
            let diff = self.doc.transact().encode_state_as_update_v1(&other);
            let (acks, mut acknowledged) = channel::channel(32);
            let writer = async {
                send.write_u8(0).await?;
                send.write_u64(revision).await?;
                write(&mut send, &diff).await?;
                loop {
                    tokio::select! {
                        update = updates.recv() => {
                            let (revision, bytes) = update?;
                            send.write_u8(0).await?;
                            send.write_u64(revision).await?;
                            write(&mut send, &bytes).await?;
                        }
                        Some(revision) = acknowledged.recv() => {
                            send.write_u8(1).await?;
                            send.write_u64(revision).await?;
                        }
                    }
                }
            };
            let reader = async {
                loop {
                    let kind = recv.read_u8().await?;
                    let revision = recv.read_u64().await?;
                    match kind {
                        0 => {
                            let (done, saved) = oneshot::channel();
                            self.notify
                                .send(Event::Update(read(&mut recv, LIMIT).await?, done))?;
                            saved.await?;
                            acks.send(revision).await?;
                        }
                        1 => self.notify.send(Event::Synced(revision))?,
                        _ => bail!("Unknown sync message"),
                    }
                }
            };
            let document = async {
                tokio::select! { r=writer => r, r=reader => r }
            };
            let mut document = std::pin::pin!(document);
            tokio::select! {
                result = &mut document => result,
                _ = self.presence.exchange(&conn, link) => document.await,
            }
        }
        .await;
        self.presence.disconnect(&conn, link);
        conn.close(0u32.into(), b"closed");
        let empty = {
            let mut trust = self.trust();
            if let Some(count) = trust.connected.get_mut(&id) {
                *count -= 1;
                if *count == 0 {
                    trust.connected.remove(&id);
                }
            }
            trust.connected.is_empty()
        };
        if empty {
            let _ = self
                .notify
                .send(Event::Status("Waiting for paired device".into()));
        }
        result
    }
}
async fn write(s: &mut iroh::endpoint::SendStream, data: &[u8]) -> Result<()> {
    ensure!(data.len() <= LIMIT, "Notebook update too large");
    s.write_u32(data.len() as u32).await?;
    s.write_all(data).await?;
    Ok(())
}
async fn read(r: &mut iroh::endpoint::RecvStream, max: usize) -> Result<Vec<u8>> {
    let len = r.read_u32().await? as usize;
    ensure!(len <= max, "Frame too large");
    let mut bytes = vec![0; len];
    r.read_exact(&mut bytes).await?;
    Ok(bytes)
}

async fn run_network(
    dir: PathBuf,
    doc: Doc,
    mut commands: channel::UnboundedReceiver<Command>,
    changes: Changes,
    notify: Notify,
    presence: Presence,
) -> Result<()> {
    let (trust, key) = Trust::open(dir)?;
    let ep = Endpoint::builder(presets::N0)
        .secret_key(key)
        .alpns(vec![ALPN.to_vec()])
        .bind()
        .await?;
    let s = Session {
        ep,
        doc,
        trust: Arc::new(Mutex::new(trust)),
        changes,
        notify,
        presence,
    };
    let mut retry = tokio::time::interval(Duration::from_secs(5));
    let mut dialing = HashSet::new();
    let (done, mut finished) = channel::unbounded_channel();
    loop {
        tokio::select! {
            Some(id) = finished.recv() => { dialing.remove(&id); }
            incoming = s.ep.accept() => {
                let Some(incoming) = incoming else { bail!("Endpoint closed") };
                let session = s.clone();
                tokio::spawn(async move {
                    if let Ok(conn) = incoming.await {
                        let _ = session.accept(conn).await;
                    }
                });
            }
            cmd = commands.recv() => match cmd {
                None => {
                    s.ep.close().await;
                    return Ok(());
                }
                Some(Command::Invite) => s.invite()?,
                Some(Command::Join(value)) => {
                    let session = s.clone();
                    tokio::spawn(async move {
                        if let Err(e) = session.join(value).await {
                            let _ = session.notify.send(Event::Status(format!("Device connection ended · {e}")));
                        }
                    });
                }
            },
            _ = retry.tick() => {
                let peers = s.trust().peers()?;
                for peer in peers {
                    if s.trust().connected.contains_key(&peer.id) || !dialing.insert(peer.id) {
                        continue;
                    }
                    let session = s.clone();
                    let finished = done.clone();
                    tokio::spawn(async move {
                        let id = peer.id;
                        let _ = session.dial(peer, None).await;
                        let _ = finished.send(id);
                    });
                }
            }
        }
    }
}
