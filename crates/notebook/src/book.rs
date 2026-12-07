use anyhow::{Context, Result};
use rusqlite::{Connection, OptionalExtension, params};
use std::{fs::File, path::PathBuf, sync::mpsc};
use uuid::Uuid;
use yrs::updates::decoder::Decode;
use yrs::{Doc, GetString, Map, ReadTxn, StateVector, Text, TextRef, Transact, Update};

pub struct Book {
    pub doc: Doc,
    pub db: Connection,
    pub dir: PathBuf,
    writes: mpsc::Receiver<Vec<u8>>,
    pending: Vec<Vec<u8>>,
    _lock: File,
}

impl Book {
    pub fn open(dir: PathBuf) -> Result<Self> {
        let mut builder = std::fs::DirBuilder::new();
        builder.recursive(true);
        #[cfg(unix)]
        std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
        builder.create(&dir)?;
        let lock = File::options()
            .create(true)
            .truncate(false)
            .write(true)
            .open(dir.join("lock"))?;
        lock.try_lock().context("Notebook is already open")?;
        let db = Connection::open(dir.join("notes.sqlite"))?;
        db.execute_batch(
            "PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS edits (data BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS recent (note TEXT PRIMARY KEY, position INTEGER NOT NULL);",
        )?;
        let doc = Doc::new();
        {
            let mut stmt = db.prepare("SELECT data FROM edits ORDER BY rowid")?;
            for row in stmt.query_map([], |r| r.get::<_, Vec<u8>>(0))? {
                doc.transact_mut().apply_update(Update::decode_v1(&row?)?)?;
            }
        }
        let (tx, writes) = mpsc::channel();
        doc.observe_update_v1("journal", move |_, e| {
            let _ = tx.send(e.update.clone());
        })?;
        Ok(Self {
            doc,
            db,
            dir,
            writes,
            pending: vec![],
            _lock: lock,
        })
    }

    pub fn apply_remote(&self, bytes: &[u8]) -> Result<()> {
        self.doc
            .transact_mut_with("remote")
            .apply_update(Update::decode_v1(bytes)?)?;
        Ok(())
    }

    pub fn save(&mut self) -> Result<Vec<Vec<u8>>> {
        self.pending.extend(self.writes.try_iter());
        if self.pending.is_empty() {
            return Ok(vec![]);
        }
        let tx = self.db.transaction()?;
        let mut seq = 0;
        for bytes in &self.pending {
            tx.execute("INSERT INTO edits(data) VALUES (?)", [bytes])?;
            seq = tx.last_insert_rowid();
        }
        if seq >= 512 {
            let snapshot = self
                .doc
                .transact()
                .encode_state_as_update_v1(&StateVector::default());
            tx.execute("DELETE FROM edits", [])?;
            tx.execute("INSERT INTO edits(data) VALUES (?)", [snapshot])?;
        }
        tx.commit()?;
        Ok(std::mem::take(&mut self.pending))
    }

    pub fn body(&self, id: &str) -> TextRef {
        self.doc.get_or_insert_text(format!("body/{id}"))
    }
    pub fn content(&self, id: &str) -> String {
        self.body(id).get_string(&self.doc.transact())
    }

    pub fn create(&self) -> String {
        let id = Uuid::new_v4().to_string();
        self.set_flag("notes", &id, true);
        id
    }

    pub fn set_flag(&self, name: &str, id: &str, value: bool) {
        let map = self.doc.get_or_insert_map(name);
        let mut tx = self.doc.transact_mut();
        if value {
            map.insert(&mut tx, id, true);
        } else {
            map.remove(&mut tx, id);
        }
    }
    pub fn flag(&self, name: &str, id: &str) -> bool {
        self.doc
            .get_or_insert_map(name)
            .contains_key(&self.doc.transact(), id)
    }
    pub fn ids(&self) -> Vec<String> {
        self.doc
            .get_or_insert_map("notes")
            .keys(&self.doc.transact())
            .map(str::to_owned)
            .collect()
    }
    pub fn visit(&self, id: &str) -> Result<()> {
        self.db.execute("INSERT OR REPLACE INTO recent VALUES (?, (SELECT coalesce(max(position),0)+1 FROM recent))",params![id])?;
        Ok(())
    }
    pub fn recency(&self, id: &str) -> i64 {
        self.db
            .query_row("SELECT position FROM recent WHERE note=?", [id], |r| {
                r.get(0)
            })
            .optional()
            .ok()
            .flatten()
            .unwrap_or_default()
    }

    pub fn edit(&self, id: &str, old: &str, new: &str, caret: usize) {
        if old == new {
            return;
        }
        let body = self.body(id);
        let (start, end, inserted) = splice(old, new, caret);
        let mut tx = self.doc.transact_mut_with("typing");
        if end > start {
            body.remove_range(&mut tx, start as u32, (end - start) as u32);
        }
        if !inserted.is_empty() {
            body.insert(&mut tx, start as u32, inserted);
        }
    }
}

pub fn splice<'a>(old: &str, new: &'a str, caret: usize) -> (usize, usize, &'a str) {
    let suffix = old
        .chars()
        .rev()
        .zip(new[caret..].chars().rev())
        .take_while(|(a, b)| a == b)
        .map(|(a, _)| a.len_utf8())
        .sum::<usize>();
    let start = old[..old.len() - suffix]
        .chars()
        .zip(new[..new.len() - suffix].chars())
        .take_while(|(a, b)| a == b)
        .map(|(a, _)| a.len_utf8())
        .sum::<usize>();
    (start, old.len() - suffix, &new[start..new.len() - suffix])
}
