import CoreText
import MarkdownEditing
import UIKit

final class MarkdownGlyphs: NSObject, NSLayoutManagerDelegate {
    static let attribute = NSAttributedString.Key("OneMDMarkdownGlyph")
    private var revealed: NSRange?
    private var tasks: [SourceMarker] = []

    func clearTasks() { tasks.removeAll(keepingCapacity: true) }

    func mark(_ markers: [SourceMarker], in storage: NSTextStorage, font: UIFont) {
        tasks.removeAll(keepingCapacity: true)
        for marker in markers {
            let symbol: String
            switch marker.kind {
            case .hidden: symbol = ""
            case .task(let checked):
                tasks.append(marker)
                symbol = checked ? "☑" : "□"
            case .bullet: symbol = "•"
            case .quoteBar: symbol = "│"
            default: continue
            }
            storage.addAttributes([Self.attribute: 0, .foregroundColor: UIColor.secondaryLabel], range: marker.range)
            if let character = symbol.utf16.first {
                let range = NSRange(location: marker.range.location, length: 1)
                let symbolFont = CTFontCreateForString(font, symbol as CFString, CFRange(location: 0, length: 1))
                storage.addAttributes([Self.attribute: Int(character), .font: symbolFont], range: range)
            }
        }
    }

    @MainActor func task(at location: CGPoint, in view: UITextView) -> SourceMarker? {
        guard !tasks.isEmpty else { return nil }
        let point = CGPoint(x: location.x - view.textContainerInset.left, y: location.y - view.textContainerInset.top)
        let layout = view.layoutManager
        let glyph = layout.glyphIndex(for: point, in: view.textContainer)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let char = layout.characterIndexForGlyph(at: glyph)
        guard let task = tasks.first(where: { NSLocationInRange(char, $0.range) }) else { return nil }
        let bounds = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: task.range, actualCharacterRange: nil),
                                         in: view.textContainer)
        return bounds.insetBy(dx: -4, dy: -4).contains(point) ? task : nil
    }

    func reveal(_ range: NSRange?, in layout: NSLayoutManager) {
        guard range != revealed, let storage = layout.textStorage else { return }
        let previous = revealed
        revealed = range
        let full = NSRange(location: 0, length: storage.length)
        for line in [previous, range].compactMap({ $0 }) {
            let clipped = NSIntersectionRange(line, full)
            if clipped.length > 0 {
                layout.invalidateGlyphs(forCharacterRange: clipped, changeInLength: 0, actualCharacterRange: nil)
            }
        }
    }

    func layoutManager(_ layout: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
                       font: UIFont, forGlyphRange glyphRange: NSRange) -> Int {
        guard let storage = layout.textStorage, glyphRange.length > 0 else { return 0 }
        var updatedGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
        var updatedProperties = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
        var changed = false
        var run = NSRange()
        var replacement: UInt16?
        for index in updatedGlyphs.indices {
            let position = characterIndexes[index]
            if let revealed, NSLocationInRange(position, revealed) { continue }
            guard position < storage.length, !updatedProperties[index].contains(.controlCharacter) else { continue }
            if !NSLocationInRange(position, run) {
                replacement = (storage.attribute(Self.attribute, at: position, effectiveRange: &run) as? NSNumber)?.uint16Value
            }
            guard var character = replacement else { continue }
            if character == 0 { updatedProperties[index].insert(.null) }
            else { CTFontGetGlyphsForCharacters(font, &character, &updatedGlyphs[index], 1) }
            changed = true
        }
        guard changed else { return 0 }
        layout.setGlyphs(updatedGlyphs, properties: updatedProperties, characterIndexes: characterIndexes,
                         font: font, forGlyphRange: glyphRange)
        return glyphRange.length
    }
}
