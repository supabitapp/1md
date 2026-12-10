use onemd_notebook::{
    book::Book,
    network::{Command, Event, Network},
    presence::Cursor,
};
use std::sync::{Arc, Mutex, MutexGuard};
use yrs::{Assoc, IndexedSequence, Transact, UndoManager};

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum NotebookError {
    #[error("{message}")]
    Failed { message: String },
}

#[derive(uniffi::Record)]
pub struct PairingInvitation {
    pub url: String,
    pub code: String,
    pub remaining_ms: u64,
}

#[uniffi::export]
pub fn is_pairing_invitation(value: String) -> bool {
    onemd_notebook::network::is_invitation(&value)
}

#[derive(Clone, Copy, Default, uniffi::Record)]
pub struct Selection {
    pub start: u32,
    pub end: u32,
}

impl Selection {
    fn from_bytes(text: &str, [a, b]: [usize; 2]) -> Option<Self> {
        Some(Self {
            start: text.get(..a)?.encode_utf16().count() as u32,
            end: text.get(..b)?.encode_utf16().count() as u32,
        })
    }

    fn bytes(self, text: &str) -> [usize; 2] {
        [self.start, self.end].map(|index| {
            let mut units = 0;
            for (byte, ch) in text.char_indices() {
                units += ch.len_utf16();
                if units > index as usize {
                    return byte;
                }
            }
            text.len()
        })
    }
}

#[derive(uniffi::Record)]
pub struct PeerSelection {
    pub device: String,
    pub selection: Selection,
    pub color: u8,
}

#[derive(uniffi::Record)]
pub struct EditorFrame {
    pub note: String,
    pub text: String,
    pub selection: Selection,
    pub peers: Vec<PeerSelection>,
    pub can_undo: bool,
    pub can_redo: bool,
    pub status: String,
}

#[derive(uniffi::Record)]
pub struct NoteEntry {
    pub id: String,
    pub title: String,
    pub preview: String,
    pub pinned: bool,
}

#[uniffi::export(callback_interface)]
pub trait NotebookListener: Send + Sync {
    fn changed(&self);
}

struct Session {
    book: Book,
    network: Network,
    undo: UndoManager,
    note: String,
    selection: Selection,
    status: String,
    save_error: Option<String>,
    invitation_ready: bool,
}

impl Session {
    fn save(&mut self) -> bool {
        match self.book.save() {
            Ok(updates) => {
                self.save_error = None;
                if !updates.is_empty() {
                    self.status = "Saved on this device".into();
                }
                for update in updates {
                    self.network.changes.publish(update);
                }
                true
            }
            Err(e) => {
                self.save_error = Some(format!("Could not save · {e}"));
                false
            }
        }
    }

    fn cursor(&self) -> Option<Cursor> {
        if self.note.is_empty() {
            return None;
        }
        let text = self.book.content(&self.note);
        let body = self.book.body(&self.note);
        let txn = self.book.doc.transact();
        let [a, b] = self
            .selection
            .bytes(&text)
            .map(|byte| body.sticky_index(&txn, byte as u32, Assoc::Before));
        Some(Cursor {
            note: self.note.clone(),
            ends: [a?, b?],
        })
    }

    fn recent(book: &Book) -> String {
        book.ids()
            .into_iter()
            .filter(|id| !book.flag("trash", id))
            .max_by_key(|id| book.recency(id))
            .unwrap_or_default()
    }

    fn open_note(&mut self, id: String) {
        self.note = id;
        self.undo = UndoManager::new();
        if !self.note.is_empty() {
            self.undo
                .expand_scope(&self.book.doc, &self.book.body(&self.note));
            self.undo.include_origin("typing");
        }
        self.selection = Selection::default();
        if !self.note.is_empty()
            && let Err(e) = self.book.visit(&self.note)
        {
            self.status = e.to_string();
        }
        self.network.presence.publish(self.cursor());
    }

    fn receive(&mut self) {
        let cursor = self.cursor();
        let mut changed = false;
        while let Ok(event) = self.network.events.try_recv() {
            match event {
                Event::Update(bytes, ack) => match self.book.apply_remote(&bytes) {
                    Ok(()) => {
                        changed = true;
                        if self.save() {
                            let _ = ack.send(());
                        }
                    }
                    Err(e) => self.status = format!("Sync error · {e}"),
                },
                Event::Status(message) => self.status = message,
                Event::Synced(revision) if revision == self.network.changes.revision() => {
                    self.status = "Synced to paired device".into();
                }
                Event::Invitation(_) => self.invitation_ready = true,
                Event::Synced(_) => {}
            }
        }
        if self.save_error.is_some() {
            self.save();
        }
        if changed {
            self.restore_cursor(cursor);
        }
    }

    fn restore_cursor(&mut self, cursor: Option<Cursor>) {
        if self.note.is_empty() || self.book.flag("trash", &self.note) {
            self.open_note(Self::recent(&self.book));
        } else if let Some(pos) = cursor.and_then(|v| v.resolve(&self.book))
            && let Some(selection) = Selection::from_bytes(&self.book.content(&self.note), pos)
        {
            self.selection = selection;
        }
        self.network.presence.publish(self.cursor());
    }

    fn frame(&self) -> EditorFrame {
        let text = if self.note.is_empty() {
            String::new()
        } else {
            self.book.content(&self.note)
        };
        let peers = self
            .network
            .presence
            .peers()
            .into_iter()
            .filter_map(|(id, peer)| {
                let cursor = peer.cursor.filter(|p| p.note == self.note)?;
                Some(PeerSelection {
                    device: peer.name,
                    color: id.as_bytes()[0] % 5,
                    selection: Selection::from_bytes(&text, cursor.resolve(&self.book)?)?,
                })
            })
            .collect();
        EditorFrame {
            note: self.note.clone(),
            text,
            selection: self.selection,
            peers,
            can_undo: self.undo.can_undo(),
            can_redo: self.undo.can_redo(),
            status: self.save_error.as_ref().unwrap_or(&self.status).clone(),
        }
    }
}

#[derive(uniffi::Object)]
pub struct Notebook {
    session: Mutex<Session>,
}

impl Notebook {
    fn session(&self) -> MutexGuard<'_, Session> {
        self.session.lock().unwrap_or_else(|e| e.into_inner())
    }
}

#[uniffi::export]
impl Notebook {
    #[uniffi::constructor]
    pub fn open(
        directory: String,
        listener: Box<dyn NotebookListener>,
    ) -> Result<Arc<Self>, NotebookError> {
        let book = Book::open(directory.into()).map_err(|e| NotebookError::Failed {
            message: e.to_string(),
        })?;
        let (wake, mut changes) = tokio::sync::mpsc::channel(1);
        let network = Network::start(book.dir.clone(), book.doc.clone(), wake);
        std::thread::spawn(move || {
            while changes.blocking_recv().is_some() {
                listener.changed();
            }
        });
        let note = Session::recent(&book);
        let mut session = Session {
            book,
            network,
            note: String::new(),
            undo: UndoManager::new(),
            selection: Selection::default(),
            status: "On this device".into(),
            save_error: None,
            invitation_ready: false,
        };
        session.open_note(note);
        Ok(Arc::new(Self {
            session: Mutex::new(session),
        }))
    }

    pub fn refresh(&self) -> EditorFrame {
        let mut s = self.session();
        s.receive();
        s.frame()
    }

    pub fn edit(&self, text: String, selection: Selection) -> EditorFrame {
        let mut s = self.session();
        if s.note.is_empty() && !text.is_empty() {
            let note = s.book.create();
            s.open_note(note);
        }
        if !s.note.is_empty() {
            s.book.edit(
                &s.note,
                &s.book.content(&s.note),
                &text,
                selection.bytes(&text)[1],
            );
            s.save();
        }
        s.selection = selection;
        s.network.presence.publish(s.cursor());
        s.frame()
    }

    pub fn move_selection(&self, selection: Selection) {
        let mut s = self.session();
        if s.selection.start != selection.start || s.selection.end != selection.end {
            s.undo.reset();
        }
        s.selection = selection;
        s.network.presence.publish(s.cursor());
    }

    pub fn notes(&self, deleted: bool, query: String) -> Vec<NoteEntry> {
        let s = self.session();
        let query = query.to_lowercase();
        let mut ids = s.book.ids();
        ids.retain(|id| s.book.flag("trash", id) == deleted);
        ids.sort_by_cached_key(|id| {
            std::cmp::Reverse((s.book.flag("pins", id), s.book.recency(id), id.clone()))
        });
        ids.into_iter()
            .filter_map(|id| {
                let text = s.book.content(&id);
                if !text.to_lowercase().contains(&query) {
                    return None;
                }
                let mut lines = text.lines().map(str::trim).filter(|line| !line.is_empty());
                let title = lines
                    .by_ref()
                    .map(|line| line.trim_start_matches('#').trim())
                    .find(|line| !line.is_empty())
                    .unwrap_or("Untitled");
                let preview = if query.is_empty() || title.to_lowercase().contains(&query) {
                    lines.next()
                } else {
                    lines.find(|line| line.to_lowercase().contains(&query))
                };
                Some(NoteEntry {
                    preview: preview
                        .map(|line| line.chars().take(160).collect())
                        .unwrap_or_else(|| {
                            let count = text.chars().count();
                            format!("{count} character{}", if count == 1 { "" } else { "s" })
                        }),
                    pinned: s.book.flag("pins", &id),
                    id,
                    title: title.to_owned(),
                })
            })
            .collect()
    }

    pub fn select(&self, note: String) -> EditorFrame {
        let mut s = self.session();
        if s.book.flag("notes", &note) && !s.book.flag("trash", &note) {
            s.open_note(note);
        }
        s.frame()
    }

    pub fn create(&self) -> EditorFrame {
        self.import_markdown(String::new())
    }

    pub fn import_markdown(&self, text: String) -> EditorFrame {
        let mut s = self.session();
        let id = s.book.create();
        s.book.edit(&id, "", &text, 0);
        s.open_note(id);
        s.save();
        s.frame()
    }

    pub fn set_deleted(&self, note: String, deleted: bool) -> EditorFrame {
        let mut s = self.session();
        if s.book.flag("notes", &note) {
            s.book.set_flag("trash", &note, deleted);
            if deleted && s.note == note {
                let next = Session::recent(&s.book);
                s.open_note(next);
            }
            s.save();
        }
        s.frame()
    }

    pub fn history(&self, redo: bool) -> EditorFrame {
        let mut s = self.session();
        let cursor = s.cursor();
        if redo {
            s.undo.redo_blocking();
        } else {
            s.undo.undo_blocking();
        }
        s.restore_cursor(cursor);
        s.save();
        s.frame()
    }

    pub fn invite(&self) {
        let mut s = self.session();
        if s.network.commands.send(Command::Invite).is_err() {
            s.status = "Sync unavailable".into();
        }
    }

    pub fn active_invitation(&self) -> Option<PairingInvitation> {
        self.session()
            .network
            .active_invitation()
            .map(|invitation| PairingInvitation {
                remaining_ms: invitation
                    .expires_at
                    .saturating_duration_since(std::time::Instant::now())
                    .as_millis() as u64,
                url: invitation.url(),
                code: invitation.code,
            })
    }

    pub fn take_invitation(&self) -> Option<String> {
        let mut session = self.session();
        if !std::mem::take(&mut session.invitation_ready) {
            return None;
        }
        session.network.active_invitation().map(|i| i.code)
    }

    pub fn join(&self, invitation: String) -> EditorFrame {
        let mut s = self.session();
        s.status = if s.network.commands.send(Command::Join(invitation)).is_ok() {
            "Connecting…".into()
        } else {
            "Sync unavailable".into()
        };
        s.frame()
    }
}
