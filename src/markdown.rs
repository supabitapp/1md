use crate::book::splice;
use gpui_kit::{FontStyle, FontWeight, HighlightStyle, component::input::TextDecoration};
use pulldown_cmark::{Event, Parser, Tag, TagEnd};
use std::ops::Range;

#[derive(Default)]
pub struct Markdown {
    pub source: String,
    pub text: String,
    hidden: Vec<Range<usize>>,
    pub decorations: Vec<TextDecoration>,
}

impl Markdown {
    pub fn new(source: String, caret: usize) -> Self {
        let mut hidden = Vec::new();
        let mut styles = Vec::new();
        let mut heading = false;
        let mut bold = false;
        let mut italic = false;
        let mut code = false;
        for (event, r) in Parser::new(&source).into_offset_iter() {
            match event {
                Event::Start(Tag::Heading { .. }) => {
                    heading = true;
                    let line = &source[r.clone()];
                    let hashes = line.bytes().take_while(|b| *b == b'#').count();
                    let end = r.start + line.trim_end_matches(['\r', '\n']).len();
                    if hashes > 0
                        && line
                            .as_bytes()
                            .get(hashes)
                            .is_some_and(|ch| matches!(ch, b' ' | b'\t'))
                        && !(r.start..=end).contains(&caret)
                    {
                        hidden.push(r.start..r.start + hashes + 1);
                    }
                }
                Event::End(TagEnd::Heading(_)) => heading = false,
                Event::Start(Tag::Strong) => bold = true,
                Event::End(TagEnd::Strong) => bold = false,
                Event::Start(Tag::Emphasis) => italic = true,
                Event::End(TagEnd::Emphasis) => italic = false,
                Event::Start(Tag::CodeBlock(_)) => code = true,
                Event::End(TagEnd::CodeBlock) => code = false,
                Event::Code(_) | Event::Text(_)
                    if heading || bold || italic || code || matches!(event, Event::Code(_)) =>
                {
                    styles.push((
                        r,
                        HighlightStyle {
                            font_weight: (heading || bold).then_some(FontWeight::BOLD),
                            font_style: italic.then_some(FontStyle::Italic),
                            fade_out: (code || matches!(event, Event::Code(_))).then_some(0.22),
                            ..Default::default()
                        },
                    ));
                }
                _ => {}
            }
        }
        let mut text = String::with_capacity(source.len());
        let mut last = 0;
        for r in &hidden {
            text.push_str(&source[last..r.start]);
            last = r.end;
        }
        text.push_str(&source[last..]);
        let mut result = Self {
            source,
            text,
            hidden,
            decorations: vec![],
        };
        result.decorations = styles
            .into_iter()
            .map(|(r, style)| {
                TextDecoration::new(result.visible(r.start)..result.visible(r.end), style)
            })
            .collect();
        result
    }

    pub fn visible(&self, source: usize) -> usize {
        source
            - self
                .hidden
                .iter()
                .map(|r| source.saturating_sub(r.start).min(r.len()))
                .sum::<usize>()
    }
    pub fn original(&self, visible: usize) -> usize {
        let mut pos = visible;
        for r in &self.hidden {
            if pos < r.start {
                break;
            }
            pos += r.len();
        }
        pos
    }

    pub fn source_range(&self, range: Range<usize>) -> Range<usize> {
        let before = |visible| {
            let mut offset = visible;
            for hidden in &self.hidden {
                if offset <= hidden.start {
                    break;
                }
                offset += hidden.len();
            }
            offset
        };
        before(range.start)..before(range.end)
    }

    pub fn edited(&self, value: &str, selection: [usize; 2]) -> (String, [usize; 2]) {
        let (start, end, inserted) = splice(&self.text, value, selection[1]);
        let a = if start == 0 && end == self.text.len() && start != end {
            0
        } else {
            self.original(start)
        };
        let b = self.original(end);
        let mut next = self.source.clone();
        next.replace_range(a..b, inserted);
        let positions = selection.map(|p| {
            if p < start {
                self.original(p)
            } else if p <= start + inserted.len() {
                a + p - start
            } else {
                self.original(end + p - start - inserted.len()) - (b - a) + inserted.len()
            }
        });
        (next, positions)
    }
}
