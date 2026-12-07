use crate::{
    Panel, State,
    presence::{Cursor, Location},
};
use gpui::{
    component::{
        ActiveTheme,
        input::{RangeDecoration, RangeDecorationStyle},
        tooltip::Tooltip,
    },
    prelude::*,
    *,
};
use iroh::EndpointId;
use yrs::{Assoc, IndexedSequence, ReadTxn, TextRef, Transact};

impl Cursor {
    pub fn resolve(&self, book: &crate::Book) -> Option<[usize; 2]> {
        let txn = book.doc.transact();
        let body = txn.get_text(format!("body/{}", self.note))?;
        let [a, b] = self.ends.each_ref().map(|anchor| {
            let offset = anchor.get_offset(&txn)?;
            (TextRef::from(offset.branch) == body).then_some(offset.index as usize)
        });
        Some([a?, b?])
    }
}

fn color(peer: EndpointId, cx: &App) -> Hsla {
    let t = cx.theme();
    [t.chart_1, t.chart_2, t.chart_3, t.chart_4, t.chart_5][peer.as_bytes()[0] as usize % 5]
}

impl State {
    pub fn publish_cursor(&self, cx: &App) {
        let Some(network) = &self.network else { return };
        let cursor = if self.active.is_empty() {
            None
        } else {
            let body = self.book.body(&self.active);
            let txn = self.book.doc.transact();
            let [a, b] = self
                .positions(cx)
                .map(|p| body.sticky_index(&txn, self.markdown.original(p) as u32, Assoc::Before));
            a.zip(b).map(|(a, b)| Cursor {
                note: self.active.clone(),
                ends: [a, b],
            })
        };
        network.presence.publish(cursor);
    }

    pub fn refresh_cursors(&mut self, cx: &mut Context<Self>) {
        self.carets.clear();
        let mut selections = Vec::new();
        for (&id, Location { name, cursor }) in &self.peers {
            let Some(cursor) = cursor.as_ref().filter(|s| s.note == self.active) else {
                continue;
            };
            let Some(pos) = cursor.resolve(&self.book) else {
                continue;
            };
            if !pos
                .iter()
                .all(|&p| self.markdown.source.is_char_boundary(p))
            {
                continue;
            }
            let [a, b] = pos.map(|p| self.markdown.visible(p));
            self.carets.push((id, name.clone(), b));
            if a != b {
                selections.push(
                    RangeDecoration::new(a.min(b)..a.max(b))
                        .with_style(RangeDecorationStyle::Fill)
                        .with_color(color(id, cx).opacity(0.22)),
                );
            }
        }
        self.peer_selections.set(selections, cx);
        cx.notify();
    }

    pub fn jump_to_peer(&mut self, id: EndpointId, w: &mut Window, cx: &mut Context<Self>) {
        let Some(cursor) = self.peers.get(&id).and_then(|p| p.cursor.as_ref()) else {
            return;
        };
        if !self.book.flag("notes", &cursor.note) || self.book.flag("trash", &cursor.note) {
            return;
        }
        let Some([_, head]) = cursor.resolve(&self.book) else {
            return;
        };
        let text = self.book.content(&cursor.note);
        if !text.is_char_boundary(head) {
            return;
        }
        if self.active != cursor.note {
            self.track(cursor.note.clone());
        }
        self.present(text, [head; 2], w, cx);
        self.show(Panel::Editor, w, cx);
        let p = self.markdown.visible(head);
        self.editor.update(cx, |e, cx| {
            e.set_selected_range_with_direction(p..p, false, cx)
        });
    }

    pub fn cursor_overlay(&self) -> impl IntoElement + use<> {
        let editor = self.editor.clone();
        let carets = self.carets.clone();
        canvas(
            move |clip, w, cx| {
                let mut markers = Vec::new();
                for (peer, name, offset) in carets {
                    let Some(bounds) = editor.read(cx).range_to_bounds(&(offset..offset)) else {
                        continue;
                    };
                    if !clip.contains(&bounds.center()) {
                        continue;
                    }
                    let height = bounds.size.height;
                    let mut mark = div()
                        .id(SharedString::from(peer.to_string()))
                        .w(px(7.))
                        .h(height)
                        .child(div().ml(px(3.)).w(px(2.)).h_full().bg(color(peer, cx)))
                        .tooltip(move |w, cx| Tooltip::new(name.clone()).build(w, cx))
                        .into_any_element();
                    mark.layout_as_root(AvailableSpace::min_size(), w, cx);
                    mark.prepaint_at(bounds.origin - point(px(3.), px(0.)), w, cx);
                    markers.push(mark);
                }
                markers
            },
            |_, markers, w, cx| {
                for mut mark in markers {
                    mark.paint(w, cx);
                }
            },
        )
        .absolute()
        .inset_0()
    }
}
