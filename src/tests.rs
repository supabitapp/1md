use super::*;
use gpui::{TestAppContext, VisualTestContext};
use std::{
    path::Path,
    time::{Duration, Instant},
};
use tempfile::tempdir;
use yrs::ReadTxn;

struct Desktop {
    state: Entity<State>,
    cx: VisualTestContext,
}

impl Desktop {
    fn open(path: &Path) -> Self {
        let app = TestAppContext::single();
        app.update(gpui::init);
        let book = Book::open(path.into()).unwrap();
        let (window, state) = app.update(|cx| {
            gpui::open_window(options(cx), cx, |w, cx| {
                cx.new(|cx| State::new(book, false, w, cx))
            })
            .unwrap()
        });
        Self {
            state,
            cx: VisualTestContext::from_window(window, &app),
        }
    }

    fn update<T>(
        &mut self,
        f: impl FnOnce(&mut State, &mut Window, &mut Context<State>) -> T,
    ) -> T {
        self.cx
            .update(|w, cx| self.state.update(cx, |s, cx| f(s, w, cx)))
    }

    fn type_text(&mut self, text: &str) {
        self.update(|s, w, c| {
            s.editor
                .update(c, |e, c| e.replace_text_in_range(None, text, w, c))
        });
    }

    fn caret(&mut self, p: usize) {
        self.update(|s, _, c| {
            s.editor.update(c, |e, c| {
                e.set_selected_range_with_direction(p..p, false, c)
            })
        });
    }

    fn source(&mut self) -> String {
        self.update(|s, _, _| s.book.content(&s.active))
    }

    fn transfer_to(&mut self, other: &mut Self) {
        let vector = other.update(|s, _, _| s.book.doc.transact().state_vector());
        let bytes = self.update(|s, _, _| s.book.doc.transact().encode_state_as_update_v1(&vector));
        other.update(|s, w, c| s.apply(w, c, |s| s.book.apply_remote(&bytes)).unwrap());
    }

    fn connect(&mut self) {
        self.update(|s, _, _| {
            s.network = Some(Network::start(
                s.book.dir.clone(),
                s.book.doc.clone(),
                tokio::sync::mpsc::channel(1).0,
            ))
        });
    }
}

#[test]
fn heading_projection_and_concurrent_edits_preserve_the_caret_and_local_undo() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = Desktop::open(a.path());
    let mut second = Desktop::open(b.path());
    first.type_text("# Trip plan");
    first.type_text("\nHello 🌍 world");
    first.update(|s, _, c| {
        assert_eq!(
            s.editor.read(c).value().as_ref(),
            "Trip plan\nHello 🌍 world"
        )
    });
    first.transfer_to(&mut second);
    second.caret(0);
    second.update(|s, _, c| assert!(s.editor.read(c).value().starts_with("# Trip plan")));
    first.caret("Trip plan\nHello 🌍".len());
    first.type_text("!");
    second.caret(0);
    second.type_text("# Packing\n");
    second.transfer_to(&mut first);
    assert_eq!(first.source(), "# Packing\n# Trip plan\nHello 🌍! world");
    first.update(|s, _, c| assert_eq!(s.positions(c), ["Packing\nTrip plan\nHello 🌍!".len(); 2]));
    first.transfer_to(&mut second);
    second.update(|s, w, c| {
        s.apply(w, c, |s| {
            assert!(s.undo.undo_blocking());
            Ok(())
        })
        .unwrap()
    });
    second.transfer_to(&mut first);
    let expected = second.source();
    assert_eq!(expected, "# Trip plan\nHello 🌍! world");
    first.update(|_, w, _| w.remove_window());
    drop(first);
    assert_eq!(Desktop::open(a.path()).source(), expected);
}

fn wait_for(a: &mut Desktop, b: &mut Desktop, ready: impl Fn(&mut Desktop, &mut Desktop) -> bool) {
    let start = Instant::now();
    while !ready(a, b) {
        assert!(
            start.elapsed() < Duration::from_secs(25),
            "Timed out waiting for peer"
        );
        a.update(State::receive);
        b.update(State::receive);
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn invitation(host: &mut Desktop) -> network::IssuedInvitation {
    host.update(|s, _, _| {
        s.command(Command::Invite);
        let net = s.network.as_ref().unwrap();
        let Event::Invitation(code) = net.events.recv_timeout(Duration::from_secs(20)).unwrap()
        else {
            panic!("Missing invitation")
        };
        let active = net.active_invitation().unwrap();
        assert_eq!(active.code, code);
        active
    })
}

fn pair(first: &mut Desktop, second: &mut Desktop) {
    first.connect();
    second.connect();
    let invite = invitation(first);
    second.update(|s, _, _| s.command(Command::Join(invite.code)));
}

#[test]
fn qr_and_clipboard_share_one_invitation_and_a_third_device_cannot_reuse_it() {
    let dirs = [tempdir().unwrap(), tempdir().unwrap(), tempdir().unwrap()];
    let [mut host, mut phone, mut other] = dirs.each_ref().map(|d| Desktop::open(d.path()));
    host.type_text("Paired via QR");
    host.connect();
    phone.connect();
    other.connect();
    let invite = invitation(&mut host);
    let copied = invitation(&mut host);
    assert_eq!(invite.code, copied.code);
    assert_eq!(invite.expires_at, copied.expires_at);
    phone.update(|s, _, _| s.command(Command::Join(invite.url())));
    wait_for(&mut host, &mut phone, |_, p| p.source() == "Paired via QR");
    host.update(|s, _, _| assert!(s.network.as_ref().unwrap().active_invitation().is_none()));
    other.update(|s, _, _| s.command(Command::Join(copied.code)));
    wait_for(&mut host, &mut other, |_, device| {
        device.update(|s, _, _| s.status.starts_with("Device connection ended"))
    });
    assert!(other.source().is_empty());
}

#[test]
fn paired_desktops_defer_remote_edits_during_composition_and_catch_up_after_restart() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = Desktop::open(a.path());
    let mut second = Desktop::open(b.path());
    first.type_text("first");
    pair(&mut first, &mut second);
    wait_for(&mut first, &mut second, |_, b| b.source() == "first");
    second.caret(5);
    second.type_text(" live");
    wait_for(&mut first, &mut second, |a, b| {
        a.source() == "first live" && b.update(|s, _, _| s.status == "Synced to paired device")
    });
    first.caret(10);
    first.update(|s, w, c| {
        s.editor.update(c, |e, c| {
            e.replace_and_mark_text_in_range(None, "に", None, w, c)
        })
    });
    second.caret(0);
    second.type_text("# ");
    first.update(|s, w, c| {
        s.receive(w, c);
        assert!(s.composing(w, c));
    });
    first.type_text("日");
    wait_for(&mut first, &mut second, |a, b| {
        a.source() == "# first live日" && b.source() == a.source()
    });
    second.update(|_, w, _| w.remove_window());
    drop(second);
    first.type_text(" offline");
    let mut restarted = Desktop::open(b.path());
    restarted.connect();
    wait_for(&mut first, &mut restarted, |a, b| {
        b.source() == "# first live日 offline"
            && a.update(|s, _, _| s.status == "Synced to paired device")
    });
}

#[test]
fn copying_formatted_text_preserves_markdown_and_newlines() {
    let doc = Markdown::new("# Trip plan\n#\n## Day one\nWalk".into(), 27);
    assert_eq!(doc.text, "Trip plan\n#\nDay one\nWalk");
    assert_eq!(&doc.source[doc.source_range(0..doc.text.len())], doc.source);
    assert_eq!(&doc.source[doc.source_range(0..12)], "# Trip plan\n#\n");
}

#[test]
fn paired_cursors_project_selections_and_jump_once() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = Desktop::open(a.path());
    let mut second = Desktop::open(b.path());
    let note = "# Trip plan\nMorning walk 🌍";
    first.type_text(note);
    pair(&mut first, &mut second);
    wait_for(&mut first, &mut second, |_, b| b.source() == note);
    second.caret(note.len());
    second.caret("Trip plan\nMorning".len());
    let saved = second.update(|s, _, _| {
        s.book
            .db
            .query_row("SELECT count(*) FROM edits", [], |row| row.get::<_, i64>(0))
            .unwrap()
    });
    first.caret(2);
    first.update(|s, _, cx| {
        s.editor.update(cx, |e, cx| {
            e.set_selected_range_with_direction(2..6, true, cx)
        })
    });
    wait_for(&mut first, &mut second, |_, b| {
        b.update(|s, _, cx| {
            s.peer_selections.get_ranges(cx).as_slice() == std::slice::from_ref(&(0..4))
                && s.carets.first().is_some_and(|v| v.2 == 0)
        })
    });
    second.update(|s, _, cx| {
        assert!(s.editor.read(cx).value().starts_with("Trip plan"));
        assert_eq!(s.positions(cx), ["Trip plan\nMorning".len(); 2]);
        assert_eq!(
            saved,
            s.book
                .db
                .query_row("SELECT count(*) FROM edits", [], |row| row.get::<_, i64>(0))
                .unwrap()
        );
    });
    first.caret(note.len());
    wait_for(&mut first, &mut second, |_, b| {
        b.update(|s, _, _| {
            s.carets
                .first()
                .is_some_and(|v| v.2 == "Trip plan\nMorning walk 🌍".len())
        })
    });
    first.update(|s, w, cx| s.create(w, cx));
    first.type_text("Other notebook page");
    first.caret(5);
    wait_for(&mut first, &mut second, |_, b| {
        b.update(|s, _, _| {
            s.carets.is_empty()
                && s.peers.values().any(|p| {
                    p.cursor
                        .as_ref()
                        .is_some_and(|cursor| cursor.resolve(&s.book) == Some([5, 5]))
                })
        })
    });
    assert_eq!(second.source(), note);
    second.update(|s, w, cx| {
        let id = *s.peers.keys().next().unwrap();
        s.show(Panel::Devices, w, cx);
        s.jump_to_peer(id, w, cx);
        assert_eq!(s.positions(cx), [5, 5]);
    });
    assert_eq!(second.source(), "Other notebook page");
    first.caret(2);
    wait_for(&mut first, &mut second, |_, b| {
        b.update(|s, _, _| s.carets.first().is_some_and(|v| v.2 == 2))
    });
    second.update(|s, _, cx| assert_eq!(s.positions(cx), [5, 5]));
    first.update(|_, w, _| w.remove_window());
    drop(first);
    let start = Instant::now();
    while !second.update(|s, w, cx| {
        s.receive(w, cx);
        s.peers.is_empty() && s.carets.is_empty()
    }) {
        assert!(start.elapsed() < Duration::from_secs(15));
        std::thread::sleep(Duration::from_millis(10));
    }
    let mut reopened = Desktop::open(a.path());
    reopened.connect();
    reopened.caret(3);
    wait_for(&mut reopened, &mut second, |_, b| {
        b.update(|s, _, _| s.carets.first().is_some_and(|v| v.2 == 3))
    });
    second.update(|s, _, cx| assert_eq!(s.positions(cx), [5, 5]));
}

#[test]
fn cursor_waits_for_its_text_without_moving_the_local_caret() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = Desktop::open(a.path());
    let mut second = Desktop::open(b.path());
    first.type_text("start");
    first.transfer_to(&mut second);
    second.caret(1);
    first.type_text(" later");
    let cursor = first.update(|s, _, _| {
        let body = s.book.body(&s.active);
        let txn = s.book.doc.transact();
        let head = body.sticky_index(&txn, 11, Assoc::Before).unwrap();
        presence::Cursor {
            note: s.active.clone(),
            ends: [head.clone(), head],
        }
    });
    let id = iroh::SecretKey::generate().public();
    second.update(|s, _, cx| {
        s.peers.insert(
            id,
            presence::Location {
                name: "Laptop".into(),
                cursor: Some(cursor),
            },
        );
        s.refresh_cursors(cx);
        assert!(s.carets.is_empty());
    });
    first.transfer_to(&mut second);
    second.update(|s, _, cx| {
        assert_eq!(s.positions(cx), [1; 2]);
        assert_eq!(s.carets[0].2, 11);
    });
}

#[test]
fn simultaneous_typists_see_both_cursors_at_the_same_insertion() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = Desktop::open(a.path());
    let mut second = Desktop::open(b.path());
    first.type_text("[]");
    pair(&mut first, &mut second);
    wait_for(&mut first, &mut second, |_, b| b.source() == "[]");
    first.caret(1);
    second.caret(1);
    first.type_text("A");
    assert_eq!(second.source(), "[]");
    second.type_text("B");
    wait_for(&mut first, &mut second, |a, b| {
        let text = a.source();
        if !matches!(text.as_str(), "[AB]" | "[BA]") || b.source() != text {
            return false;
        }
        let a_head = text.find('A').unwrap() + 1;
        let b_head = text.find('B').unwrap() + 1;
        [(a, a_head, b_head), (b, b_head, a_head)]
            .into_iter()
            .all(|(editor, local, remote)| {
                editor.update(|s, _, cx| {
                    s.positions(cx) == [local; 2]
                        && s.carets.first().is_some_and(|peer| peer.2 == remote)
                })
            })
    });
}
