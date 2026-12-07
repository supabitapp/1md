use super::{Command, Panel, State, keyboard};
use pulldown_cmark::{Event, Parser, Tag, TagEnd};
use rune::{
    Cx, El, ScrollSpec, Span, Tx, col, el, row, text, text_input,
    tok::{self, Theme, type_},
};

fn title(body: &str) -> &str {
    body.lines()
        .map(|l| l.trim().trim_start_matches('#').trim())
        .find(|l| !l.is_empty())
        .unwrap_or("Untitled")
}
fn styles(body: &str, t: Theme) -> Vec<Span> {
    let mut spans = Vec::new();
    let mut strong = false;
    let mut emphasis = false;
    let mut code = false;
    let mut heading = false;
    for (event, r) in Parser::new(body).into_offset_iter() {
        match event {
            Event::Start(Tag::Heading { .. }) => heading = true,
            Event::End(TagEnd::Heading(_)) => heading = false,
            Event::Start(Tag::Strong) => strong = true,
            Event::End(TagEnd::Strong) => strong = false,
            Event::Start(Tag::Emphasis) => emphasis = true,
            Event::End(TagEnd::Emphasis) => emphasis = false,
            Event::Start(Tag::CodeBlock(_)) => code = true,
            Event::End(TagEnd::CodeBlock) => code = false,
            Event::Code(_) => spans.push(Span::new(r.start, r.end).mono().bg(t.card, 1.0)),
            Event::Text(_) if strong || heading || emphasis || code => {
                let mut span = Span::new(r.start, r.end);
                if heading || strong {
                    span = span.weight(type_::TITLE.weight);
                }
                if heading {
                    span = span.size(type_::TITLE.size * 1.55);
                }
                if emphasis {
                    span = span.italic();
                }
                if code {
                    span = span.mono();
                }
                spans.push(span);
            }
            _ => {}
        }
    }
    spans
}
fn button(label: &str, t: Theme, f: impl Fn(&mut State, &mut Tx) + 'static) -> El {
    row()
        .key(label)
        .role("button")
        .label(label)
        .px(10.)
        .h(30.)
        .radius(6.)
        .center_y()
        .hover(t.control_track)
        .focusable(true)
        .child(text(label).font(type_::LABEL).color(t.text))
        .on_press_tx(f)
}
fn viewport(key: &str) -> El {
    col()
        .key(key)
        .w_full()
        .grow(1.)
        .min_h(0.)
        .scroll(ScrollSpec {
            stick_bottom: false,
        })
}
pub fn view(s: &State, cx: &mut Cx<State>) -> El {
    let t = tok::theme(cx.system_dark());
    let bar = row()
        .w_full()
        .h(46.)
        .px(16.)
        .center_y()
        .gap(4.)
        .child(button("Notes", t, State::pick))
        .child(
            text(title(&s.editor.text))
                .grow(1.)
                .truncate()
                .font(type_::TITLE)
                .color(t.text_secondary),
        )
        .child(button("New note", t, State::new_note))
        .child(button("Devices", t, |s, tx| {
            s.panel = Panel::Devices;
            s.field.replace_text("");
            tx.focus_when_shown("invitation", false);
        }));
    let mut root = col()
        .w_full()
        .h_full()
        .fill(t.bg)
        .child(bar)
        .child(el().w_full().h(1.).fill(t.separator));
    if s.panel != Panel::Devices {
        let editor = text_input(&s.editor, type_::BODY.lh(23.))
            .key("editor")
            .w_full()
            .min_h(190.)
            .color(t.text)
            .label("Markdown note")
            .placeholder("Start writing…", t.text_secondary)
            .autofocus()
            .spans(styles(&s.editor.text, t))
            .on_edit(|s: &mut State| &mut s.editor)
            .on_input_key(keyboard)
            .on_submit(|s: &mut State, _| {
                s.editor.insert("\n");
                s.edit();
            })
            .on_input_change(|s: &mut State, _| s.edit());
        root =
            root.child(viewport("note-scroll").child(col().w_full().px(32.).py(26.).child(editor)));
    }
    match s.panel {
        Panel::Editor => {}
        Panel::Notes => {
            let field = text_input(&s.field, type_::BODY)
                .key("query")
                .single_line()
                .w_full()
                .padding(12.)
                .radius(6.)
                .fill(t.card)
                .color(t.text)
                .placeholder("Search notes…", t.text_secondary)
                .label("Search notes")
                .on_edit(|s: &mut State| &mut s.field)
                .on_input_key(keyboard)
                .on_input_change(|s: &mut State, _| s.selection = 0)
                .on_submit(|s: &mut State, tx| {
                    if let Some(id) = s.notes().get(s.selection) {
                        s.activate(id.clone(), tx);
                    }
                });
            let mut list = col().w_full().gap(3.);
            let notes = s.notes();
            if notes.is_empty() {
                let message = if !s.field.text.is_empty() {
                    "No matching notes"
                } else if s.trash {
                    "No deleted notes"
                } else {
                    "No notes yet"
                };
                list = list.child(
                    text(message)
                        .padding(12.)
                        .font(type_::BODY)
                        .color(t.text_secondary),
                );
            }
            for (i, id) in notes.into_iter().enumerate() {
                let body = s.book.content(&id);
                let open = id.clone();
                let pin = id.clone();
                let mut line = row()
                    .key(format!("row-{id}"))
                    .w_full()
                    .px(8.)
                    .center_y()
                    .radius(6.);
                if i == s.selection {
                    line = line.fill(t.card);
                }
                line = line.child(
                    col()
                        .grow(1.)
                        .min_w(0.)
                        .py(8.)
                        .gap(3.)
                        .role("button")
                        .child(
                            text(title(&body))
                                .truncate()
                                .font(type_::TITLE)
                                .color(t.text),
                        )
                        .child(
                            text(format!("{} characters", body.chars().count()))
                                .font(type_::LABEL)
                                .color(t.text_secondary),
                        )
                        .on_press_tx(move |s: &mut State, tx| s.activate(open.clone(), tx)),
                );
                if s.trash {
                    line = line.child(button("Restore", t, move |s, tx| {
                        s.activate(id.clone(), tx)
                    }));
                } else {
                    let pinned = s.book.flag("pins", &id);
                    line = line
                        .child(button(
                            if pinned { "Unpin" } else { "Pin" },
                            t,
                            move |s, _| {
                                s.book.set_flag("pins", &pin, !pinned);
                                s.save();
                            },
                        ))
                        .child(button("Trash", t, move |s, _| {
                            s.book.set_flag("trash", &id, true);
                            if s.active == id {
                                s.select(String::new());
                                s.panel = Panel::Notes;
                            }
                            s.save();
                        }));
                }
                list = list.child(line);
            }
            let picker = col()
                .key("picker")
                .role("dialog")
                .label("Notes")
                .w_full()
                .max_w(460.)
                .h_full()
                .max_h(350.)
                .radius(12.)
                .border(1., t.card_border)
                .shadow(8., 28., t.shadow)
                .fill(t.bg)
                .modal_tx(true, |s: &mut State, tx| {
                    s.panel = Panel::Editor;
                    tx.focus_when_shown("editor", false);
                })
                .child(col().w_full().px(12.).py(10.).child(field))
                .child(viewport("notes-scroll").child(col().w_full().px(12.).child(list)))
                .child(
                    row()
                        .px(20.)
                        .child(button(
                            if s.trash {
                                "All notes"
                            } else {
                                "Recently deleted"
                            },
                            t,
                            |s, _| {
                                s.trash = !s.trash;
                                s.selection = 0;
                            },
                        ))
                        .child(el().grow(1.))
                        .child(button("New note", t, State::new_note)),
                );
            root = root.child(
                el().pin(Some(0.), Some(0.), Some(0.), Some(0.))
                    .padding(24.)
                    .center()
                    .fill(t.shadow_soft)
                    .child(picker),
            );
        }
        Panel::Devices => {
            root = root.child(
                col()
                    .grow(1.)
                    .w_full()
                    .padding(26.)
                    .gap(12.)
                    .child(text("Pair a device").font(type_::TITLE).color(t.text))
                    .child(
                        text("Copy an invitation to another desktop to sync both notebooks.")
                            .color(t.text_secondary)
                            .wrap(),
                    )
                    .child(button("Copy invitation", t, |s, _| {
                        s.command(Command::Invite)
                    }))
                    .child(
                        text_input(&s.field, type_::BODY)
                            .key("invitation")
                            .single_line()
                            .padding(10.)
                            .fill(t.card)
                            .w_full()
                            .color(t.text)
                            .label("Invitation")
                            .placeholder("Paste an invitation", t.text_secondary)
                            .on_edit(|s: &mut State| &mut s.field),
                    )
                    .child(button("Join device", t, |s, _| {
                        let value = s.field.text.clone();
                        s.field.replace_text("");
                        s.status = "Connecting…".into();
                        s.command(Command::Join(value));
                    })),
            );
        }
    }
    root.child(
        row()
            .w_full()
            .px(20.)
            .h(34.)
            .center_y()
            .child(
                text(s.save_error.as_ref().unwrap_or(&s.status))
                    .font(type_::LABEL)
                    .color(t.text_secondary),
            )
            .child(el().grow(1.))
            .children((s.panel == Panel::Devices).then(|| {
                button("Done", t, |s, tx| {
                    s.panel = Panel::Editor;
                    tx.focus_when_shown("editor", false);
                })
            })),
    )
}
