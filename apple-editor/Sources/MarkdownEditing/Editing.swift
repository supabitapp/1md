import Foundation

public struct MarkdownEdit {
    public let range: NSRange
    public let text: String
    public let selection: NSRange

    public init(range: NSRange, text: String, selection: NSRange) {
        self.range = range
        self.text = text
        self.selection = selection
    }
}

public extension Projection {
    func edit(after newText: String, selection: NSRange, replacing hint: NSRange? = nil) -> MarkdownEdit? {
        guard !newText.utf8.elementsEqual(text.utf8) else { return nil }
        let old = text as NSString, new = newText as NSString
        var start = 0
        let prefixLimit = min(hint?.location ?? old.length, old.length, new.length)
        while start < prefixLimit, old.character(at: start) == new.character(at: start) { start += 1 }
        var oldEnd = old.length, newEnd = new.length
        let suffixLimit = max(start, hint.map(NSMaxRange) ?? start)
        while oldEnd > suffixLimit, newEnd > start, old.character(at: oldEnd - 1) == new.character(at: newEnd - 1) {
            oldEnd -= 1
            newEnd -= 1
        }
        if start > 0, start < old.length, (0xDC00...0xDFFF).contains(old.character(at: start)) { start -= 1 }
        if oldEnd < old.length, (0xDC00...0xDFFF).contains(old.character(at: oldEnd)) { oldEnd += 1; newEnd += 1 }
        let range = sourceRange(NSRange(location: start, length: oldEnd - start))
        let inserted = new.substring(with: NSRange(location: start, length: newEnd - start))
        func sourceOffset(_ position: Int) -> Int {
            if position < start { return original(position) }
            if position <= newEnd { return range.location + position - start }
            return original(oldEnd + position - newEnd) + inserted.utf16.count - range.length
        }
        let caret = sourceOffset(selection.location)
        return MarkdownEdit(range: range, text: inserted,
                            selection: NSRange(location: caret, length: sourceOffset(NSMaxRange(selection)) - caret))
    }
}

public extension MarkdownPage {
    func continuingList(at caret: NSRange) -> MarkdownEdit? {
        let text = source as NSString
        guard caret.length == 0, caret.location <= text.length else { return nil }
        let line = text.lineRange(for: caret)
        guard let prefix = listPrefixes[line.location], caret.location >= NSMaxRange(prefix) else { return nil }
        let body = text.substring(with: NSRange(location: NSMaxRange(prefix), length: NSMaxRange(line) - NSMaxRange(prefix)))
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return MarkdownEdit(range: prefix, text: "", selection: NSRange(location: line.location, length: 0))
        }
        let raw = text.substring(with: prefix)
        var next = raw.replacingOccurrences(of: #"\[[xX]\]"#, with: "[ ]", options: .regularExpression)
        if let digits = next.range(of: #"^[ \t]*\d+"#, options: .regularExpression),
           let number = next[digits].firstIndex(where: { $0.isNumber }), let ordinal = Int(next[number..<digits.upperBound]) {
            next.replaceSubrange(number..<digits.upperBound, with: String(ordinal + 1))
        }
        let newline = text.substring(with: line).hasSuffix("\r\n") || (NSMaxRange(line) == text.length && source.contains("\r\n")) ? "\r\n" : "\n"
        let inserted = newline + next
        return MarkdownEdit(range: caret, text: inserted, selection: NSRange(location: caret.location + inserted.utf16.count, length: 0))
    }
}
