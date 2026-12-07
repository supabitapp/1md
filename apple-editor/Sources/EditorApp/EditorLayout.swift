import AppKit

extension NSAttributedString.Key {
    static let inlineFill = Self("OneMDInlineFill")
    static let blockFill = Self("OneMDBlockFill")
}

final class EditorLayout: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        guard let storage = textStorage else { return }
        let visible = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        for key in [NSAttributedString.Key.blockFill, .inlineFill] {
            storage.enumerateAttribute(key, in: visible) { value, chars, _ in
                guard let color = value as? NSColor else { return }
                let span = glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
                enumerateLineFragments(forGlyphRange: span) { line, _, container, lineGlyphs, _ in
                    let part = NSIntersectionRange(span, lineGlyphs)
                    guard part.length > 0 else { return }
                    var box = line
                    if key == .inlineFill {
                        let font = storage.attribute(.font, at: self.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? NSFont
                        guard let font else { return }
                        box = self.boundingRect(forGlyphRange: part, in: container)
                        box.origin.y = line.minY + self.location(forGlyphAt: part.location).y - font.ascender - 1
                        box.size.height = ceil(font.ascender - font.descender) + 2
                        box = box.insetBy(dx: -1, dy: 0)
                    } else {
                        var block = NSRange()
                        storage.attribute(.blockFill, at: chars.location, effectiveRange: &block)
                        let all = self.glyphRange(forCharacterRange: block, actualCharacterRange: nil)
                        box.origin.x = 0
                        box.size.width = max(1, container.containerSize.width - 28)
                        if part.location == all.location { box.origin.y -= 19; box.size.height += 19 }
                        if NSMaxRange(part) == NSMaxRange(all) { box.size.height += 19 }
                    }
                    color.setFill()
                    NSBezierPath(roundedRect: box.offsetBy(dx: origin.x, dy: origin.y), xRadius: 3, yRadius: 3).fill()
                }
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }
}
