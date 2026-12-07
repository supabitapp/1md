use super::{Command, InviteAction, Panel, State};
use gpui_kit::{
    assets::IconName as Glyph,
    component::{
        ActiveTheme, Disableable, Icon, Selectable, Sizable, TitleBar,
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
        .w(px(40.))
        .h(px(32.))
        .flex_shrink_0()
        .icon(Icon::new(icon))
        .accessibility_label(label)
        .tooltip(label)
}

fn character_count(body: &str) -> String {
    let n = body.chars().count();
    format!("{n} character{}", if n == 1 { "" } else { "s" })
}

impl State {
    fn picker(&self, height: Pixels, c: &mut Context<Self>) -> Div {
        let ids = self.notes(c);
        let mut rows = v_flex()
            .id("note-results")
            .track_scroll(&self.list_scroll)
            .max_h((height - px(174.)).min(px(310.)))
            .overflow_y_scroll()
            .px_2()
            .pb_2();
        if ids.is_empty() {
            let (heading, hint) = if !self.field.read(c).value().is_empty() {
                (
                    "No matching notes",
                    "Try another word from the title or text.",
                )
            } else if self.trash {
                ("Trash is empty", "Deleted notes appear here for recovery.")
            } else {
                ("No notes yet", "Create a note to start writing.")
            };
            rows = rows.child(
                v_flex()
                    .items_center()
                    .justify_center()
                    .gap_1()
                    .py_4()
                    .child(
                        div()
                            .text_sm()
                            .font_weight(FontWeight::MEDIUM)
                            .child(heading),
                    )
                    .child(
                        div()
                            .text_xs()
                            .text_color(c.theme().muted_foreground)
                            .child(hint),
                    ),
            );
        }
        for (i, id) in ids.into_iter().enumerate() {
            let body = self.book.content(&id);
            let mut lines = body.lines().map(str::trim).filter(|line| !line.is_empty());
            lines.next();
            let preview = lines
                .next()
                .map(str::to_owned)
                .unwrap_or_else(|| character_count(&body));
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
                .when(self.selection != i, |d| d.hover(|d| d.bg(c.theme().muted)))
                .child(
                    v_flex()
                        .id(("open", i))
                        .role(Role::Button)
                        .aria_label(title(&body).to_owned())
                        .min_w_0()
                        .flex_1()
                        .py_2()
                        .px_1()
                        .gap(px(2.))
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
                                .truncate()
                                .child(preview),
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
                        tool(("pin", i), if pinned { "Unpin" } else { "Pin" }, Glyph::Pin)
                            .toggled(pinned)
                            .selected(pinned)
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
                    .px_4()
                    .h(px(50.))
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
                            .aria_label(if self.trash {
                                "Search deleted notes"
                            } else {
                                "Search notes"
                            })
                            .appearance(false)
                            .bordered(false),
                    ),
            )
            .child(
                div()
                    .px_4()
                    .pt_2()
                    .pb_1()
                    .text_xs()
                    .font_weight(FontWeight::MEDIUM)
                    .text_color(c.theme().muted_foreground)
                    .child(if self.trash {
                        "Recently deleted"
                    } else {
                        "Notes"
                    }),
            )
            .child(rows)
            .child(
                h_flex()
                    .justify_between()
                    .border_t_1()
                    .border_color(c.theme().border)
                    .bg(c.theme().muted.opacity(0.4))
                    .px_2()
                    .py_1()
                    .child(
                        Button::new("deleted")
                            .ghost()
                            .small()
                            .icon(Icon::new(if self.trash {
                                Glyph::ArrowLeft
                            } else {
                                Glyph::Trash
                            }))
                            .label(if self.trash {
                                "All notes"
                            } else {
                                "Recently deleted"
                            })
                            .on_click(c.listener(|s, _, w, c| {
                                s.trash = !s.trash;
                                s.field.update(c, |field, c| {
                                    field.set_value("", w, c);
                                    field.set_placeholder(
                                        if s.trash {
                                            "Search deleted notes…"
                                        } else {
                                            "Search notes…"
                                        },
                                        w,
                                        c,
                                    );
                                });
                                s.field.focus_handle(c).focus(w, c);
                                s.list_scroll.scroll_to_item(0);
                                s.selection = 0;
                                c.notify();
                            })),
                    )
                    .child(
                        Button::new("create-note")
                            .ghost()
                            .small()
                            .icon(Icon::new(Glyph::Plus))
                            .label("New note")
                            .on_click(c.listener(|s, _, w, c| s.create(w, c))),
                    ),
            )
    }
    fn devices(&self, height: Pixels, c: &mut Context<Self>) -> Div {
        let mut body = v_flex()
            .gap_3()
            .px_4()
            .py_3()
            .child(
                v_flex()
                    .gap_1()
                    .child(
                        div()
                            .text_sm()
                            .font_weight(FontWeight::SEMIBOLD)
                            .child("Invite a device"),
                    )
                    .child(
                        div()
                            .text_sm()
                            .text_color(c.theme().muted_foreground)
                            .child("Scan the code in 1md on your phone, or copy the invitation."),
                    )
                    .child(
                        h_flex()
                            .gap_2()
                            .child(
                                Button::new("show-qr")
                                    .outline()
                                    .small()
                                    .label(if self.invitation_qr.is_some() {
                                        "Hide QR code"
                                    } else {
                                        "Show QR code"
                                    })
                                    .on_click(c.listener(|s, _, _, c| {
                                        if s.invitation_qr.take().is_some() {
                                            c.notify();
                                        } else {
                                            s.request_invitation(InviteAction::Show, c);
                                        }
                                    })),
                            )
                            .child(
                                Button::new("invite")
                                    .ghost()
                                    .small()
                                    .icon(Icon::new(Glyph::Copy))
                                    .label("Copy invitation")
                                    .on_click(c.listener(|s, _, _, c| {
                                        s.request_invitation(InviteAction::Copy, c)
                                    })),
                            ),
                    )
                    .when_some(self.invitation_qr.as_ref(), |column, qr| {
                        column.child(
                            v_flex()
                                .items_center()
                                .gap_1()
                                .pt_2()
                                .child(qr.image())
                                .child(
                                    div()
                                        .text_xs()
                                        .text_color(c.theme().muted_foreground)
                                        .child("Single use · expires in 5 minutes"),
                                ),
                        )
                    }),
            )
            .child(
                v_flex()
                    .gap_2()
                    .border_t_1()
                    .border_color(c.theme().border)
                    .pt_3()
                    .child(
                        div()
                            .text_sm()
                            .font_weight(FontWeight::SEMIBOLD)
                            .child("Join with an invitation"),
                    )
                    .child(
                        h_flex()
                            .gap_2()
                            .child(
                                div()
                                    .flex_1()
                                    .min_w_0()
                                    .child(Input::new(&self.field).aria_label("Invitation")),
                            )
                            .child(
                                Button::new("join")
                                    .primary()
                                    .label("Join")
                                    .accessibility_label("Join device")
                                    .disabled(self.field.read(c).value().trim().is_empty())
                                    .on_click(c.listener(|s, _, w, c| s.join(w, c))),
                            ),
                    ),
            );
        if !self.peers.is_empty() {
            let mut peers = v_flex().gap_1().child(
                div()
                    .text_xs()
                    .font_weight(FontWeight::MEDIUM)
                    .text_color(c.theme().muted_foreground)
                    .child("Online devices"),
            );
            for (&id, peer) in &self.peers {
                let target = peer.cursor.as_ref().filter(|cursor| {
                    self.book.flag("notes", &cursor.note)
                        && !self.book.flag("trash", &cursor.note)
                        && cursor.resolve(&self.book).is_some()
                });
                peers = peers.child(
                    h_flex()
                        .gap_2()
                        .min_h(px(36.))
                        .child(Icon::new(Glyph::Laptop).small())
                        .child(
                            div()
                                .flex_1()
                                .min_w_0()
                                .truncate()
                                .text_sm()
                                .child(peer.name.clone()),
                        )
                        .when(target.is_some(), |row| {
                            row.child(
                                Button::new(SharedString::from(id.to_string()))
                                    .ghost()
                                    .small()
                                    .label("Go to note")
                                    .accessibility_label(format!("Jump to {}", peer.name))
                                    .on_click(
                                        c.listener(move |s, _, w, c| s.jump_to_peer(id, w, c)),
                                    ),
                            )
                        }),
                );
            }
            body = body.child(peers);
        }
        v_flex()
            .child(
                h_flex()
                    .px_4()
                    .h(px(48.))
                    .justify_between()
                    .border_b_1()
                    .border_color(c.theme().border)
                    .child(
                        div()
                            .text_lg()
                            .font_weight(FontWeight::SEMIBOLD)
                            .child("Devices"),
                    )
                    .child(
                        tool("dismiss", "Close", Glyph::X)
                            .on_click(c.listener(|s, _, w, c| s.show(Panel::Editor, w, c))),
                    ),
            )
            .child(
                div()
                    .id("pairing-options")
                    .max_h(height - px(112.))
                    .overflow_y_scroll()
                    .child(body),
            )
            .child(
                div()
                    .px_4()
                    .py_2()
                    .bg(c.theme().muted.opacity(0.4))
                    .border_t_1()
                    .border_color(c.theme().border)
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
    fn render(&mut self, w: &mut Window, c: &mut Context<Self>) -> impl IntoElement {
        let toolbar = TitleBar::new().child(
            h_flex()
                .w_full()
                .gap_1()
                .pr_2()
                .child(
                    div()
                        .flex_1()
                        .truncate()
                        .min_w_0()
                        .text_sm()
                        .font_weight(FontWeight::MEDIUM)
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
                .child(div().mx_1().w(px(1.)).h(px(14.)).bg(c.theme().border))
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
                    .w_full()
                    .max_w(px(800.))
                    .mx_auto()
                    .px(if w.viewport_size().width < px(520.) {
                        px(12.)
                    } else {
                        px(36.)
                    })
                    .pt_6()
                    .child(editor)
                    .child(self.cursor_overlay()),
            )
            .child(
                h_flex()
                    .gap_3()
                    .items_center()
                    .h(px(32.))
                    .flex_shrink_0()
                    .px_4()
                    .border_t_1()
                    .border_color(c.theme().border)
                    .text_xs()
                    .text_color(c.theme().muted_foreground)
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .truncate()
                            .child(self.save_error.as_ref().unwrap_or(&self.status).clone()),
                    )
                    .child(
                        div()
                            .flex_shrink_0()
                            .font_features(FontFeatures(std::sync::Arc::new(vec![(
                                "tnum".into(),
                                1,
                            )])))
                            .child(character_count(&self.markdown.source)),
                    ),
            );
        if self.panel != Panel::Editor {
            let content = if self.panel == Panel::Notes {
                self.picker(w.viewport_size().height, c)
            } else {
                self.devices(w.viewport_size().height, c)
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
                            .occlude()
                            .bg(c.theme().background.opacity(0.68))
                            .on_click(c.listener(|s, _, w, c| s.show(Panel::Editor, w, c))),
                    )
                    .child(
                        div()
                            .relative()
                            .occlude()
                            .overflow_hidden()
                            .w(w.viewport_size().width - px(32.))
                            .max_w(px(464.))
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
