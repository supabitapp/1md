extern crate gpui_kit as gpui;
use onemd_notebook::{book, network, presence};
mod cursors;
mod markdown;
mod view;

use book::Book;
use gpui_kit::{
    App, AppContext, Bounds, ClipboardItem, Context, Entity, EntityInputHandler, Focusable,
    ScrollHandle, Subscription, Window, WindowBounds, WindowOptions,
    component::{
        TitleBar,
        input::{EditorState, InputState},
    },
    px, size,
};
use markdown::Markdown;
use network::{Command, Event, Network};
use std::{path::PathBuf, time::Duration};
use yrs::{Assoc, IndexedSequence, Transact, UndoManager};

#[derive(Clone, Copy, PartialEq)]
enum Panel {
    Editor,
    Notes,
    Devices,
}
struct State {
    book: Book,
    active: String,
    editor: Entity<EditorState>,
    markdown: Markdown,
    undo: UndoManager,
    decorations: gpui::component::input::TextDecorationCollection,
    network: Option<Network>,
    peers: std::collections::BTreeMap<iroh::EndpointId, presence::Location>,
    carets: Vec<(iroh::EndpointId, String, usize)>,
    peer_selections: gpui::component::input::RangeDecorationCollection,
    status: String,
    save_error: Option<String>,
    panel: Panel,
    field: Entity<InputState>,
    trash: bool,
    selection: usize,
    list_scroll: ScrollHandle,
    caret_line: usize,
    _subscriptions: Vec<Subscription>,
}
impl State {
    fn new(book: Book, online: bool, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let editor = cx.new(|cx| {
            EditorState::new(window, cx)
                .soft_wrap(true)
                .line_number(false)
                .smart_indent(false)
                .folding(false)
                .indent_guides(false)
                .placeholder("Start writing…")
        });
        let decorations = editor.update(cx, |e, c| e.create_decorations_collection(vec![], c));
        let peer_selections =
            editor.update(cx, |e, c| e.create_range_decorations_collection(vec![], c));
        let field = cx.new(|cx| InputState::new(window, cx));
        let subscriptions = vec![
            cx.observe_in(&editor, window, |s, _, w, c| {
                s.read_editor(w, c);
                s.receive(w, c);
            }),
            cx.subscribe_in(
                &field,
                window,
                |s, _, _: &gpui::component::input::InputEvent, _, cx| {
                    s.selection = 0;
                    s.list_scroll.scroll_to_item(0);
                    cx.notify();
                },
            ),
        ];
        let network = online.then(|| {
            let (wake, mut rx) = tokio::sync::mpsc::channel(1);
            cx.spawn_in(window, async move |view, cx| {
                while rx.recv().await.is_some() {
                    if view.update_in(cx, State::receive).is_err() {
                        break;
                    }
                }
            })
            .detach();
            Network::start(book.dir.clone(), book.doc.clone(), wake)
        });
        let mut s = Self {
            decorations,
            peer_selections,
            peers: Default::default(),
            carets: vec![],
            book,
            active: String::new(),
            editor,
            markdown: Markdown::default(),
            undo: UndoManager::new(),
            network,
            status: "On this device".into(),
            save_error: None,
            panel: Panel::Editor,
            field,
            trash: false,
            selection: 0,
            list_scroll: ScrollHandle::new(),
            caret_line: 0,
            _subscriptions: subscriptions,
        };
        s.select(s.recent(), window, cx);
        s
    }
    fn recent(&self) -> String {
        self.book
            .ids()
            .into_iter()
            .filter(|id| !self.book.flag("trash", id))
            .max_by_key(|id| self.book.recency(id))
            .unwrap_or_default()
    }
    fn track(&mut self, id: String) {
        self.active = id;
        self.undo = UndoManager::new();
        if !self.active.is_empty() {
            self.undo
                .expand_scope(&self.book.doc, &self.book.body(&self.active));
            self.undo.include_origin("typing");
            if let Err(e) = self.book.visit(&self.active) {
                self.status = e.to_string();
            }
        }
    }
    fn select(&mut self, id: String, w: &mut Window, c: &mut Context<Self>) {
        self.track(id);
        let text = if self.active.is_empty() {
            String::new()
        } else {
            self.book.content(&self.active)
        };
        let end = text.len();
        self.present(text, [end; 2], w, c);
        self.show(Panel::Editor, w, c);
    }
    fn present(&mut self, text: String, pos: [usize; 2], w: &mut Window, c: &mut Context<Self>) {
        self.caret_line = text[..pos[1]].rfind('\n').map_or(0, |v| v + 1);
        let mut doc = Markdown::new(text, pos[1]);
        let [a, b] = pos.map(|p| doc.visible(p));
        self.editor.update(c, |input, c| {
            if input.value().as_ref() != doc.text {
                let scroll = input.scroll_offset();
                input.set_value(doc.text.clone(), w, c);
                input.set_selected_range_with_direction(a.min(b)..a.max(b), a > b, c);
                input.set_scroll_offset(scroll, c);
            } else if input.selected_range() != (a.min(b)..a.max(b))
                || input.is_selection_reversed() != (a > b)
            {
                input.set_selected_range_with_direction(a.min(b)..a.max(b), a > b, c);
            }
        });
        self.decorations
            .set(std::mem::take(&mut doc.decorations), c);
        self.markdown = doc;
        self.publish_cursor(c);
        self.refresh_cursors(c);
    }
    fn positions(&self, c: &App) -> [usize; 2] {
        let e = self.editor.read(c);
        let r = e.selected_range();
        if e.is_selection_reversed() {
            [r.end, r.start]
        } else {
            [r.start, r.end]
        }
    }
    fn composing(&self, w: &mut Window, c: &mut Context<Self>) -> bool {
        self.editor
            .update(c, |e, c| e.marked_text_range(w, c).is_some())
    }
    fn read_editor(&mut self, w: &mut Window, c: &mut Context<Self>) {
        if self.composing(w, c) {
            return;
        }
        let value = self.editor.read(c).value();
        let pos = self.positions(c);
        if value.as_ref() != self.markdown.text {
            let (text, pos) = self.markdown.edited(&value, pos);
            self.edit(text, pos, w, c);
        } else {
            let pos = pos.map(|p| self.markdown.original(p));
            if self.markdown.source[..pos[1]]
                .rfind('\n')
                .map_or(0, |v| v + 1)
                != self.caret_line
            {
                self.present(self.markdown.source.clone(), pos, w, c);
            }
        }
        self.publish_cursor(c);
    }
    fn edit(&mut self, text: String, pos: [usize; 2], w: &mut Window, c: &mut Context<Self>) {
        if self.active.is_empty() {
            self.track(self.book.create());
        }
        self.book
            .edit(&self.active, &self.markdown.source, &text, pos[1]);
        self.save();
        self.present(text, pos, w, c);
    }
    fn save(&mut self) {
        match self.book.save() {
            Err(e) => self.save_error = Some(format!("Could not save · {e}")),
            Ok(updates) => {
                self.save_error = None;
                if !updates.is_empty() {
                    self.status = "Saved on this device".into();
                }
                if let Some(n) = &self.network {
                    for u in updates {
                        n.changes.publish(u);
                    }
                }
            }
        }
    }
    fn apply(
        &mut self,
        w: &mut Window,
        c: &mut Context<Self>,
        change: impl FnOnce(&mut Self) -> anyhow::Result<()>,
    ) -> anyhow::Result<()> {
        self.read_editor(w, c);
        let doc = self.book.doc.clone();
        let body = self.book.body(&self.active);
        let anchors = {
            let t = doc.transact();
            self.positions(c)
                .map(|p| body.sticky_index(&t, self.markdown.original(p) as u32, Assoc::Before))
        };
        change(self)?;
        if self.active.is_empty() || self.book.flag("trash", &self.active) {
            self.track(self.recent());
            let value = self.book.content(&self.active);
            self.present(value, [0; 2], w, c);
        } else {
            let text = self.book.content(&self.active);
            if self.markdown.source != text {
                let pos = {
                    let t = doc.transact();
                    anchors.map(|p| {
                        p.and_then(|v| v.get_offset(&t))
                            .map_or(0, |v| v.index as usize)
                    })
                };
                self.present(text, pos, w, c);
            } else {
                self.refresh_cursors(c);
            }
        }
        self.save();
        c.notify();
        Ok(())
    }
    fn receive(&mut self, w: &mut Window, c: &mut Context<Self>) {
        if let Some(network) = &self.network {
            let peers = network.presence.peers();
            if self.peers != peers {
                self.peers = peers;
                self.refresh_cursors(c);
            }
        }
        if self.composing(w, c) {
            return;
        }
        while let Some(e) = self.network.as_ref().and_then(|n| n.events.try_recv().ok()) {
            match e {
                Event::Invitation(code) => {
                    c.write_to_clipboard(ClipboardItem::new_string(code.clone()));
                    c.spawn(async move |_, c| {
                        c.background_executor()
                            .timer(Duration::from_secs(300))
                            .await;
                        c.update(|c| {
                            if c.read_from_clipboard().and_then(|i| i.text()).as_deref()
                                == Some(&code)
                            {
                                c.write_to_clipboard(ClipboardItem::new_string(String::new()));
                            }
                        });
                    })
                    .detach();
                    self.status = "Invitation copied · expires in 5 minutes".into();
                }
                Event::Status(v) => self.status = v,
                Event::Synced(rev) => {
                    if self
                        .network
                        .as_ref()
                        .is_some_and(|n| n.changes.revision() == rev)
                    {
                        self.status = "Synced to paired device".into();
                    }
                }
                Event::Update(bytes, done) => {
                    if let Err(e) = self.apply(w, c, |s| s.book.apply_remote(&bytes)) {
                        self.status = format!("Sync error · {e}");
                    } else if self.save_error.is_none() {
                        let _ = done.send(());
                    }
                }
            }
            c.notify();
        }
    }
    fn notes(&self, c: &App) -> Vec<String> {
        let query = self.field.read(c).value().to_lowercase();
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
    fn show(&mut self, p: Panel, w: &mut Window, c: &mut Context<Self>) {
        self.panel = p;
        self.selection = 0;
        self.trash = false;
        if p == Panel::Editor {
            self.editor.focus_handle(c).focus(w, c);
        } else {
            self.field.update(c, |e, c| {
                e.set_value("", w, c);
                e.set_placeholder(
                    if p == Panel::Notes {
                        "Search notes…"
                    } else {
                        "Paste an invitation"
                    },
                    w,
                    c,
                );
            });
            self.field.focus_handle(c).focus(w, c);
        }
        c.notify();
    }
    fn create(&mut self, w: &mut Window, c: &mut Context<Self>) {
        self.select(self.book.create(), w, c);
        self.save();
    }
    fn activate(&mut self, id: String, w: &mut Window, c: &mut Context<Self>) {
        if self.trash {
            self.book.set_flag("trash", &id, false);
            self.save();
        }
        self.select(id, w, c);
    }
    fn command(&mut self, cmd: Command) {
        if self
            .network
            .as_ref()
            .is_none_or(|n| n.commands.send(cmd).is_err())
        {
            self.status = "Sync unavailable".into();
        }
    }
}
fn options(cx: &App) -> WindowOptions {
    WindowOptions {
        window_bounds: Some(WindowBounds::Windowed(Bounds::centered(
            None,
            size(px(720.), px(520.)),
            cx,
        ))),
        window_min_size: Some(size(px(390.), px(300.))),
        ..TitleBar::window_options()
    }
}
fn main() -> anyhow::Result<()> {
    let profile = std::env::var_os("ONEMD_DATA_DIR").map(PathBuf::from);
    #[cfg(feature = "capture")]
    if let Some(path) = std::env::args().skip_while(|s| s != "--snap").nth(1) {
        let temporary = tempfile::tempdir()?;
        return snapshot(
            Book::open(profile.unwrap_or_else(|| temporary.path().into()))?,
            path,
        );
    }
    let dir = profile
        .or_else(|| dirs::data_local_dir().map(|p| p.join("1md")))
        .ok_or_else(|| anyhow::anyhow!("Missing data directory"))?;
    let book = Book::open(dir)?;
    gpui_kit::application()
        .with_assets(gpui_kit::assets::AllAssets)
        .run(move |cx| {
            gpui_kit::init(cx);
            view::init(cx);
            cx.on_window_closed(|cx, _| {
                if cx.windows().is_empty() {
                    cx.quit();
                }
            })
            .detach();
            if let Err(e) = gpui_kit::open_window(options(cx), cx, |w, c| {
                w.set_window_title("1md");
                c.new(|cx| State::new(book, true, w, cx))
            }) {
                eprintln!("Could not open 1md: {e}");
                cx.quit();
            }
            cx.activate(true);
        });
    Ok(())
}
#[cfg(all(feature = "capture", any(target_os = "linux", target_os = "macos")))]
fn snapshot(book: Book, path: String) -> anyhow::Result<()> {
    use gpui::test::TestWindowExt;
    let mut cx = gpui::HeadlessAppContext::with_platform(
        gpui::platform::current_platform(true).text_system(),
        std::sync::Arc::new(gpui::assets::AllAssets),
        gpui::platform::current_headless_renderer,
    );
    cx.update(gpui::init);
    let (handle, _) = cx.update(|c| {
        gpui::open_window(options(c), c, |w, c| {
            c.new(|cx| State::new(book, false, w, cx))
        })
    })?;
    cx.update_window(handle, |_, w, c| w.render_frame(c))?;
    cx.capture_screenshot(handle)?.save(path)?;
    Ok(())
}
#[cfg(all(
    feature = "capture",
    not(any(target_os = "linux", target_os = "macos"))
))]
fn snapshot(_: Book, _: String) -> anyhow::Result<()> {
    anyhow::bail!("GPUI offscreen rendering requires macOS or Linux")
}
#[cfg(test)]
mod tests;
