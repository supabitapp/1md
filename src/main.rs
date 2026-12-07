mod book;
mod network;
mod view;
use anyhow::{Context, Result};
use book::Book;
use network::{Command, Event, Network};
use rune::{AppSpec, Key, KeyEvent, TextEdit, Tx};
use std::path::PathBuf;
use yrs::{Assoc, IndexedSequence, Transact, UndoManager, Update, updates::decoder::Decode};

#[derive(PartialEq)]
enum Panel {
    Editor,
    Notes,
    Devices,
}
struct State {
    book: Book,
    active: String,
    editor: TextEdit,
    undo: UndoManager,
    network: Option<Network>,
    status: String,
    save_error: Option<String>,
    panel: Panel,
    field: TextEdit,
    trash: bool,
    selection: usize,
}

impl State {
    fn open(dir: PathBuf) -> Result<Self> {
        let book = Book::open(dir)?;
        let id = book
            .ids()
            .into_iter()
            .filter(|id| !book.flag("trash", id))
            .max_by_key(|id| book.recency(id))
            .unwrap_or_default();
        let mut state = Self {
            book,
            active: String::new(),
            editor: TextEdit::new(""),
            undo: UndoManager::new(),
            network: None,
            status: "On this device".into(),
            save_error: None,
            panel: Panel::Editor,
            field: TextEdit::new(""),
            trash: false,
            selection: 0,
        };
        state.select(id);
        Ok(state)
    }
    fn select(&mut self, id: String) {
        self.active = id;
        self.undo = UndoManager::new();
        let value = if self.active.is_empty() {
            String::new()
        } else {
            self.undo
                .expand_scope(&self.book.doc, &self.book.body(&self.active));
            self.undo.include_origin("typing");
            if let Err(e) = self.book.visit(&self.active) {
                self.status = e.to_string();
            }
            self.book.content(&self.active)
        };
        self.editor.replace_text(value);
        self.panel = Panel::Editor;
    }
    fn new_note(&mut self, tx: &mut Tx) {
        self.select(self.book.create());
        self.save();
        tx.focus_when_shown("editor", false);
    }
    fn edit(&mut self) {
        if self.active.is_empty() {
            if self.editor.text.is_empty() {
                return;
            }
            let draft = self.editor.clone();
            self.select(self.book.create());
            self.editor = draft;
        }
        let old = self.book.content(&self.active);
        self.book
            .edit(&self.active, &old, &self.editor.text, self.editor.focus);
        self.save();
    }
    fn save(&mut self) {
        match self.book.save() {
            Err(e) => self.save_error = Some(format!("Could not save · {e}")),
            Ok(updates) => {
                self.save_error = None;
                if let Some(n) = &self.network {
                    for update in updates {
                        n.changes.publish(update);
                        self.status = "Saved on this device".into();
                    }
                }
            }
        }
    }
    fn notes(&self) -> Vec<String> {
        let query = self.field.text.to_lowercase();
        let mut ids = self.book.ids();
        ids.retain(|id| {
            self.book.flag("trash", id) == self.trash
                && self.book.content(id).to_lowercase().contains(&query)
        });
        ids.sort_by_cached_key(|id| {
            std::cmp::Reverse((
                self.book.flag("pins", id),
                self.book.recency(id),
                id.clone(),
            ))
        });
        ids
    }
    fn pick(&mut self, tx: &mut Tx) {
        self.panel = Panel::Notes;
        self.trash = false;
        self.selection = 0;
        self.field.replace_text("");
        tx.focus_when_shown("query", false);
    }
    fn activate(&mut self, id: String, tx: &mut Tx) {
        if self.trash {
            self.book.set_flag("trash", &id, false);
            self.save();
        }
        self.select(id);
        tx.focus_when_shown("editor", false);
    }
    fn command(&mut self, c: Command) {
        if self
            .network
            .as_ref()
            .is_none_or(|n| n.commands.send(c).is_err())
        {
            self.status = "Sync unavailable".into();
        }
    }
    fn apply(&mut self, change: impl FnOnce(&mut Self) -> Result<()>) -> Result<()> {
        let doc = self.book.doc.clone();
        let body = self.book.body(&self.active);
        let positions = {
            let t = doc.transact();
            [self.editor.anchor, self.editor.focus]
                .map(|p| body.sticky_index(&t, p as u32, Assoc::Before))
        };
        change(self)?;
        if self.active.is_empty() || self.book.flag("trash", &self.active) {
            let id = self
                .book
                .ids()
                .into_iter()
                .filter(|id| !self.book.flag("trash", id))
                .max_by_key(|id| self.book.recency(id))
                .unwrap_or_default();
            let panel = std::mem::replace(&mut self.panel, Panel::Editor);
            self.select(id);
            self.panel = panel;
        } else {
            let new = self.book.content(&self.active);
            if new != self.editor.text {
                let t = doc.transact();
                let [a, b] = positions.map(|p| {
                    p.and_then(|v| v.get_offset(&t))
                        .map_or(0, |v| v.index as usize)
                });
                self.editor.replace_text(new);
                self.editor.set_selection(a, b);
            }
        }
        self.save();
        Ok(())
    }
}
fn keyboard(s: &mut State, k: &KeyEvent, tx: &mut Tx) -> bool {
    if k.is_command('k') {
        s.pick(tx);
    } else if k.is_command('n') {
        s.new_note(tx);
    } else if s.panel == Panel::Editor && (k.is_command('z') || k.is_command('y')) {
        let _ = s.apply(|s| {
            if k.mods.shift || k.is_command('y') {
                s.undo.redo_blocking();
            } else {
                s.undo.undo_blocking();
            }
            Ok(())
        });
    } else if s.panel != Panel::Editor && k.key == Key::Escape {
        s.panel = Panel::Editor;
        tx.focus_when_shown("editor", false);
    } else if s.panel == Panel::Notes && matches!(k.key, Key::Down | Key::Up | Key::Enter) {
        let ids = s.notes();
        match k.key {
            Key::Up => s.selection = s.selection.saturating_sub(1),
            Key::Down => s.selection = (s.selection + 1).min(ids.len().saturating_sub(1)),
            _ => {
                if let Some(id) = ids.get(s.selection) {
                    s.activate(id.clone(), tx)
                }
            }
        }
        if let Some(id) = ids.get(s.selection) {
            tx.scroll_into_view(format!("row-{id}"));
        }
    } else {
        return false;
    }
    true
}
fn poll(s: &mut State, _: f64, tx: &mut Tx) -> bool {
    if s.editor.is_composing() {
        return false;
    }
    let mut changed = false;
    while let Some(e) = s.network.as_ref().and_then(|n| n.events.try_recv().ok()) {
        changed = true;
        match e {
            Event::Status(v) => s.status = v,
            Event::Invitation(v) => {
                tx.copy_secret(v, std::time::Duration::from_secs(300));
                s.status = "Invitation copied · expires in 5 minutes".into();
            }
            Event::Synced(revision) => {
                if s.network
                    .as_ref()
                    .is_some_and(|n| n.changes.revision() == revision)
                {
                    s.status = "Synced to paired device".into();
                }
            }
            Event::Update(bytes, done) => {
                if let Err(e) = s.apply(|s| {
                    s.book
                        .doc
                        .transact_mut_with("remote")
                        .apply_update(Update::decode_v1(&bytes)?)?;
                    Ok(())
                }) {
                    s.status = format!("Sync error · {e}");
                } else if s.save_error.is_none() {
                    let _ = done.send(());
                }
            }
        }
    }
    changed
}
fn main() {
    rune::run(AppSpec {
        setup: Some(|s: &mut State, wake| {
            s.network = Some(Network::start(s.book.dir.clone(), s.book.doc.clone(), wake));
        }),
        poll: Some(poll),
        on_key: Some(keyboard),
        ..AppSpec::new(
            "1md",
            (720.0, 520.0),
            || {
                let dir = std::env::var_os("ONEMD_DATA_DIR")
                    .map(PathBuf::from)
                    .or_else(|| dirs::data_local_dir().map(|p| p.join("1md")));
                match dir
                    .context("Missing local data directory")
                    .and_then(State::open)
                {
                    Ok(s) => s,
                    Err(e) => {
                        eprintln!("Could not open 1md: {e:#}");
                        std::process::exit(1);
                    }
                }
            },
            view::view,
        )
    });
}

#[cfg(test)]
mod tests;
