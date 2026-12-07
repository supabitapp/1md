use super::*;
use std::{
    sync::Arc,
    time::{Duration, Instant},
};
use tempfile::tempdir;
use yrs::ReadTxn;

fn transfer(from: &State, to: &mut State) {
    let vector = to.book.doc.transact().state_vector();
    let bytes = from.book.doc.transact().encode_state_as_update_v1(&vector);
    to.apply(|s| {
        s.book
            .doc
            .transact_mut_with("remote")
            .apply_update(Update::decode_v1(&bytes)?)?;
        Ok(())
    })
    .unwrap();
}
fn type_text(s: &mut State, text: &str) {
    s.editor.insert(text);
    s.edit();
}

#[test]
fn offline_edits_keep_selection_and_local_undo_after_reopen() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = State::open(a.path().into()).unwrap();
    let mut second = State::open(b.path().into()).unwrap();
    type_text(&mut first, "Hello 🌍 world");
    transfer(&first, &mut second);
    first.editor.set_caret(10);
    type_text(&mut first, "!");
    second.editor.set_caret(0);
    type_text(&mut second, "# Title\n");
    transfer(&second, &mut first);
    assert_eq!(first.editor.text, "# Title\nHello 🌍! world");
    assert_eq!(first.editor.focus, 19);
    transfer(&first, &mut second);
    second
        .apply(|s| {
            assert!(s.undo.undo_blocking());
            Ok(())
        })
        .unwrap();
    assert_eq!(second.editor.text, "Hello 🌍! world");
    transfer(&second, &mut first);
    drop(first);
    let loaded = State::open(a.path().into()).unwrap();
    assert_eq!(loaded.editor.text, second.editor.text);
}

fn network(s: &mut State) {
    s.network = Some(Network::start(
        s.book.dir.clone(),
        s.book.doc.clone(),
        Arc::new(|| {}),
    ));
}
fn receive(s: &mut State) -> Event {
    s.network
        .as_ref()
        .unwrap()
        .events
        .recv_timeout(Duration::from_secs(20))
        .unwrap()
}
fn wait_for(a: &mut State, b: &mut State, ready: impl Fn(&State, &State) -> bool) {
    let start = Instant::now();
    while !ready(a, b) {
        assert!(
            start.elapsed() < Duration::from_secs(25),
            "{} · {}",
            a.status,
            b.status
        );
        poll(a, 0., &mut Tx::default());
        poll(b, 0., &mut Tx::default());
        std::thread::sleep(Duration::from_millis(5));
    }
}

#[test]
fn pairs_over_quic_then_catches_up_after_restart() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = State::open(a.path().into()).unwrap();
    let mut second = State::open(b.path().into()).unwrap();
    type_text(&mut first, "first");
    network(&mut first);
    network(&mut second);
    first.command(Command::Invite);
    let Event::Invitation(invite) = receive(&mut first) else {
        panic!("missing invitation")
    };
    second.command(Command::Join(invite));
    wait_for(&mut first, &mut second, |_, b| b.editor.text == "first");
    second.editor.set_caret(5);
    type_text(&mut second, " live");
    wait_for(&mut first, &mut second, |a, b| {
        a.editor.text == "first live" && b.status == "Synced to paired device"
    });
    first.editor.set_caret(10);
    first
        .editor
        .ime(&rune::Ime::Preedit("に".into(), Some((3, 3)), vec![]));
    second.editor.set_caret(0);
    type_text(&mut second, "# ");
    assert!(!poll(&mut first, 0., &mut Tx::default()));
    assert!(first.editor.is_composing());
    first.editor.ime(&rune::Ime::Commit("日".into()));
    first.edit();
    wait_for(&mut first, &mut second, |a, b| {
        a.editor.text == "# first live日" && b.editor.text == a.editor.text
    });
    drop(second);
    first.editor.set_caret(first.editor.text.len());
    type_text(&mut first, " offline");
    let mut restarted = State::open(b.path().into()).unwrap();
    network(&mut restarted);
    wait_for(&mut first, &mut restarted, |a, b| {
        b.editor.text == "# first live日 offline" && a.status == "Synced to paired device"
    });
}
