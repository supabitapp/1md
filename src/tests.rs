use super::*;
use gpui::{TestAppContext, VisualTestContext};
use std::{path::Path, time::Instant};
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
        other.update(|s, w, c| {
            s.apply(w, c, |s| {
                s.book
                    .doc
                    .transact_mut_with("remote")
                    .apply_update(Update::decode_v1(&bytes)?)?;
                Ok(())
            })
            .unwrap()
        });
    }

    fn connect(&mut self) {
        self.update(|s, _, _| {
            s.network = Some(Network::start(
                s.book.dir.clone(),
                s.book.doc.clone(),
                Arc::new(|| {}),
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

#[test]
fn paired_desktops_defer_remote_edits_during_composition_and_catch_up_after_restart() {
    let a = tempdir().unwrap();
    let b = tempdir().unwrap();
    let mut first = Desktop::open(a.path());
    let mut second = Desktop::open(b.path());
    first.type_text("first");
    first.connect();
    second.connect();
    let invite = first.update(|s, _, _| {
        s.command(Command::Invite);
        let Event::Invitation(code) = s
            .network
            .as_ref()
            .unwrap()
            .events
            .recv_timeout(Duration::from_secs(20))
            .unwrap()
        else {
            panic!("Missing invitation")
        };
        code
    });
    second.update(|s, _, _| s.command(Command::Join(invite)));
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
