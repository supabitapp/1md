use super::{Command, Panel, State};
use gpui_kit::{
    assets::IconName as Glyph,
    component::{
        ActiveTheme, Icon, Sizable, TitleBar,
        button::{Button, ButtonVariants},
        h_flex,
        input::{self, Editor, Input},
        v_flex,
    },
    prelude::*,
    *,
};

gpui_kit::actions!(notebook, [FindNote, NewNote]);
pub fn init(cx: &mut App) {
    let (find, new) = if cfg!(target_os = "macos") {
        ("cmd-k", "cmd-n")
    } else {
        ("ctrl-k", "ctrl-n")
    };
    cx.bind_keys([
        KeyBinding::new(find, FindNote, None),
        KeyBinding::new(new, NewNote, None),
    ]);
}

fn title(source: &str) -> &str {
    source
        .lines()
        .map(|l| l.trim().trim_start_matches('#').trim())
        .find(|s| !s.is_empty())
        .unwrap_or("Untitled")
}
fn tool(id: impl Into<ElementId>, label: &'static str, icon: Glyph) -> Button {
    Button::new(id)
        .ghost()
        .small()
        .icon(Icon::new(icon))
        .accessibility_label(label)
        .tooltip(label)
}

impl State {
    fn picker(&self, c: &mut Context<Self>) -> Div {
        let ids = self.notes(c);
        let mut rows = v_flex()
            .id("note-results")
            .track_scroll(&self.list_scroll)
            .max_h(px(272.))
            .overflow_y_scroll()
            .p_1();
        if ids.is_empty() {
            rows = rows.child(
                div()
                    .p_3()
                    .text_sm()
                    .text_color(c.theme().muted_foreground)
                    .child(if self.trash {
                        "No deleted notes"
                    } else {
                        "No matching notes"
                    }),
            );
        }
        for (i, id) in ids.into_iter().enumerate() {
            let body = self.book.content(&id);
            let pinned = self.book.flag("pins", &id);
            let open = id.clone();
            let pin = id.clone();
            let remove = id;
            let mut line = h_flex()
                .id(("note", i))
                .px_2()
                .gap_1()
                .rounded_md()
                .when(self.selection == i, |d| d.bg(c.theme().accent))
                .hover(|d| d.bg(c.theme().accent))
                .child(
                    v_flex()
                        .id(("open", i))
                        .role(Role::Button)
                        .aria_label(title(&body).to_owned())
                        .min_w_0()
                        .flex_1()
                        .py_2()
                        .cursor_pointer()
                        .child(
                            div()
                                .truncate()
                                .text_sm()
                                .font_weight(FontWeight::MEDIUM)
                                .child(title(&body).to_owned()),
                        )
                        .child(
                            div()
                                .text_xs()
                                .text_color(c.theme().muted_foreground)
                                .child(format!("{} characters", body.chars().count())),
                        )
                        .on_click(c.listener(move |s, _, w, c| s.activate(open.clone(), w, c))),
                );
            if self.trash {
                line = line.child(
                    tool(("restore", i), "Restore", Glyph::RotateCcw)
                        .on_click(c.listener(move |s, _, w, c| s.activate(remove.clone(), w, c))),
                );
            } else {
                line = line
                    .child(
                        tool(
                            ("pin", i),
                            if pinned { "Unpin" } else { "Pin" },
                            if pinned { Glyph::PinOff } else { Glyph::Pin },
                        )
                        .on_click(c.listener(move |s, _, _, c| {
                            s.book.set_flag("pins", &pin, !pinned);
                            s.save();
                            c.notify();
                        })),
                    )
                    .child(
                        tool(("trash", i), "Move to trash", Glyph::Trash).on_click(c.listener(
                            move |s, _, w, c| {
                                s.book.set_flag("trash", &remove, true);
                                s.save();
                                if s.active == remove {
                                    s.select(s.recent(), w, c);
                                    s.show(Panel::Notes, w, c);
                                }
                                s.selection = 0;
                                c.notify();
                            },
                        )),
                    );
            }
            rows = rows.child(line);
        }
        v_flex()
            .child(
                h_flex()
                    .px_3()
                    .gap_2()
                    .border_b_1()
                    .border_color(c.theme().border)
                    .child(
                        Icon::new(Glyph::Search)
                            .small()
                            .text_color(c.theme().muted_foreground),
                    )
                    .child(
                        Input::new(&self.field)
                            .aria_label("Search notes")
                            .appearance(false)
                            .bordered(false),
                    ),
            )
            .child(rows)
            .child(
                h_flex()
                    .justify_between()
                    .border_t_1()
                    .border_color(c.theme().border)
                    .p_1()
                    .child(
                        Button::new("deleted")
                            .ghost()
                            .small()
                            .label(if self.trash {
                                "All notes"
                            } else {
                                "Recently deleted"
                            })
                            .on_click(c.listener(|s, _, _, c| {
                                s.trash = !s.trash;
                                s.selection = 0;
                                c.notify();
                            })),
                    )
                    .child(
                        tool("create-note", "New note", Glyph::Plus)
                            .on_click(c.listener(|s, _, w, c| s.create(w, c))),
                    ),
            )
    }
    fn devices(&self, c: &mut Context<Self>) -> Div {
        v_flex()
            .p_5()
            .gap_3()
            .child(
                h_flex()
                    .justify_between()
                    .child(div().text_lg().font_weight(FontWeight::SEMIBOLD).child(
                        if self.peers.is_empty() {
                            "Pair a device"
                        } else {
                            "Devices"
                        },
                    ))
                    .child(
                        tool("dismiss", "Close", Glyph::X)
                            .on_click(c.listener(|s, _, w, c| s.show(Panel::Editor, w, c))),
                    ),
            )
            .children(self.peers.iter().filter_map(|(&id, peer)| {
                let cursor = peer.cursor.as_ref()?;
                if !self.book.flag("notes", &cursor.note)
                    || self.book.flag("trash", &cursor.note)
                    || cursor.resolve(&self.book).is_none()
                {
                    return None;
                }
                Some(
                    Button::new(SharedString::from(id.to_string()))
                        .ghost()
                        .label(format!("Jump to {}", peer.name))
                        .on_click(c.listener(move |s, _, w, c| s.jump_to_peer(id, w, c))),
                )
            }))
            .child(
                div()
                    .text_sm()
                    .text_color(c.theme().muted_foreground)
                    .child("Copy an invitation to your other desktop to sync both notebooks."),
            )
            .child(
                Button::new("invite")
                    .outline()
                    .label("Copy invitation")
                    .on_click(c.listener(|s, _, _, _| s.command(Command::Invite))),
            )
            .child(Input::new(&self.field).aria_label("Invitation"))
            .child(
                Button::new("join")
                    .primary()
                    .label("Join device")
                    .on_click(c.listener(|s, _, w, c| s.join(w, c))),
            )
            .child(
                div()
                    .text_xs()
                    .text_color(c.theme().muted_foreground)
                    .child(self.status.clone()),
            )
    }
    fn join(&mut self, w: &mut Window, c: &mut Context<Self>) {
        let code = self.field.read(c).value().to_string();
        if code.trim().is_empty() {
            return;
        }
        self.field.update(c, |e, c| e.set_value("", w, c));
        self.status = "Connecting…".into();
        self.command(Command::Join(code));
        c.notify();
    }
    fn navigate(&mut self, down: bool, c: &mut Context<Self>) {
        if self.panel != Panel::Notes {
            c.propagate();
            return;
        }
        c.stop_propagation();
        let n = self.notes(c).len();
        self.selection = if down {
            (self.selection + 1).min(n.saturating_sub(1))
        } else {
            self.selection.saturating_sub(1)
        };
        self.list_scroll.scroll_to_item(self.selection);
        c.notify();
    }
    fn copy_markdown(&mut self, cut: bool, w: &mut Window, c: &mut Context<Self>) {
        let selection = self.editor.read(c).selected_range();
        if self.panel != Panel::Editor || selection.is_empty() || self.composing(w, c) {
            c.propagate();
            return;
        }
        let range = self.markdown.source_range(selection);
        c.stop_propagation();
        c.write_to_clipboard(ClipboardItem::new_string(
            self.markdown.source[range.clone()].to_owned(),
        ));
        if cut {
            let mut text = self.markdown.source.clone();
            let caret = range.start;
            text.replace_range(range, "");
            self.edit(text, [caret; 2], w, c);
        }
    }
    fn history(&mut self, redo: bool, w: &mut Window, c: &mut Context<Self>) {
        if self.panel != Panel::Editor || self.composing(w, c) {
            c.propagate();
            return;
        }
        c.stop_propagation();
        if let Err(e) = self.apply(w, c, |s| {
            if redo {
                s.undo.redo_blocking();
            } else {
                s.undo.undo_blocking();
            }
            Ok(())
        }) {
            self.status = e.to_string();
        }
    }
}
impl Render for State {
    fn render(&mut self, _: &mut Window, c: &mut Context<Self>) -> impl IntoElement {
        let toolbar = TitleBar::new().child(
            h_flex()
                .w_full()
                .gap_1()
                .pr_2()
                .child(
                    div()
                        .flex_1()
                        .truncate()
                        .text_sm()
                        .text_color(c.theme().muted_foreground)
                        .child(title(&self.markdown.source).to_owned()),
                )
                .child(
                    tool("notes", "Find a note", Glyph::Search)
                        .on_click(c.listener(|s, _, w, c| s.show(Panel::Notes, w, c))),
                )
                .child(
                    tool("new", "New note", Glyph::Plus)
                        .on_click(c.listener(|s, _, w, c| s.create(w, c))),
                )
                .child(
                    tool("devices", "Devices", Glyph::MonitorSmartphone)
                        .on_click(c.listener(|s, _, w, c| s.show(Panel::Devices, w, c))),
                ),
        );
        let editor = Editor::new(&self.editor)
            .aria_label("Markdown note")
            .appearance(false)
            .bordered(false)
            .font_family(c.theme().font_family.clone())
            .text_size(px(18.))
            .line_height(px(29.))
            .h_full();
        let mut root = v_flex()
            .size_full()
            .relative()
            .bg(c.theme().background)
            .text_color(c.theme().foreground)
            .on_action(c.listener(|s, _: &FindNote, w, c| s.show(Panel::Notes, w, c)))
            .on_action(c.listener(|s, _: &NewNote, w, c| s.create(w, c)))
            .capture_action(c.listener(|s, _: &input::Copy, w, c| s.copy_markdown(false, w, c)))
            .capture_action(c.listener(|s, _: &input::Cut, w, c| s.copy_markdown(true, w, c)))
            .capture_action(c.listener(|s, _: &input::Undo, w, c| s.history(false, w, c)))
            .capture_action(c.listener(|s, _: &input::Redo, w, c| s.history(true, w, c)))
            .capture_action(c.listener(|s, _: &input::MoveDown, _, c| s.navigate(true, c)))
            .capture_action(c.listener(|s, _: &input::MoveUp, _, c| s.navigate(false, c)))
            .capture_action(c.listener(|s, _: &input::Enter, w, c| match s.panel {
                Panel::Notes => {
                    c.stop_propagation();
                    if let Some(id) = s.notes(c).get(s.selection) {
                        s.activate(id.clone(), w, c);
                    }
                }
                Panel::Devices => {
                    c.stop_propagation();
                    s.join(w, c);
                }
                _ => c.propagate(),
            }))
            .capture_action(c.listener(|s, _: &input::Escape, w, c| {
                if s.panel == Panel::Editor {
                    c.propagate();
                } else {
                    c.stop_propagation();
                    s.show(Panel::Editor, w, c);
                }
            }))
            .child(toolbar)
            .child(
                div()
                    .relative()
                    .overflow_hidden()
                    .flex_1()
                    .min_h_0()
                    .px_6()
                    .pt_5()
                    .child(editor)
                    .child(self.cursor_overlay()),
            )
            .child(
                h_flex()
                    .justify_between()
                    .px_5()
                    .pb_2()
                    .text_xs()
                    .text_color(c.theme().muted_foreground)
                    .child(self.save_error.as_ref().unwrap_or(&self.status).clone())
                    .child(format!(
                        "{} characters",
                        self.markdown.source.chars().count()
                    )),
            );
        if self.panel != Panel::Editor {
            let content = if self.panel == Panel::Notes {
                self.picker(c)
            } else {
                self.devices(c)
            };
            root = root.child(
                div()
                    .absolute()
                    .inset_0()
                    .flex()
                    .items_center()
                    .justify_center()
                    .child(
                        div()
                            .id("backdrop")
                            .absolute()
                            .inset_0()
                            .bg(c.theme().background.opacity(0.55))
                            .on_click(c.listener(|s, _, w, c| s.show(Panel::Editor, w, c))),
                    )
                    .child(
                        div()
                            .relative()
                            .w_4_5()
                            .max_w(px(450.))
                            .rounded_xl()
                            .shadow_xl()
                            .border_1()
                            .border_color(c.theme().border)
                            .bg(c.theme().popover)
                            .child(content),
                    ),
            );
        }
        root
    }
}
