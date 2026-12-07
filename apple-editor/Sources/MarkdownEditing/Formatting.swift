import Foundation

public enum MarkdownCommand: Hashable, Sendable {
    case heading(Int), paragraph, bullet, numbered, task, quote
    case bold, italic, underline, strikethrough, highlight, code
    case link, image, table, codeBlock, divider

    public var title: String {
        switch self {
        case .heading(let level): "Heading \(level)"
        case .paragraph: "Body"
        case .bullet: "Bulleted list"
        case .numbered: "Numbered list"
        case .task: "Checklist"
        case .quote: "Quote"
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strikethrough: "Strikethrough"
        case .highlight: "Highlight"
        case .code: "Inline code"
        case .link: "Link"
        case .image: "Image"
        case .table: "Table"
        case .codeBlock: "Code block"
        case .divider: "Divider"
        }
    }

    public var symbol: String {
        switch self {
        case .heading, .paragraph: "textformat.size"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .task: "checklist"
        case .quote: "text.quote"
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        case .highlight: "highlighter"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .link: "link"
        case .image: "photo"
        case .table: "tablecells"
        case .codeBlock: "curlybraces"
        case .divider: "minus"
        }
    }

    public static let headings = [.paragraph] + (1...6).map(Self.heading)
    public static let lists: [Self] = [.bullet, .numbered, .task]
    public static let inline: [Self] = [.bold, .italic, .underline, .strikethrough, .highlight, .code]
    public static let inserts: [Self] = [.link, .image, .table, .codeBlock, .divider]

    public func edit(in source: String, selection: NSRange) -> MarkdownEdit? {
        let text = source as NSString
        guard selection.location >= 0, selection.location <= text.length, selection.length >= 0,
              selection.length <= text.length - selection.location else { return nil }
        let selected = text.substring(with: selection)
        func replace(_ value: String, offset: Int, length: Int = 0, range: NSRange? = nil) -> MarkdownEdit {
            let range = range ?? selection
            return MarkdownEdit(range: range, text: value, selection: NSRange(location: range.location + offset, length: length))
        }
        switch self {
        case .heading, .paragraph, .bullet, .numbered, .task, .quote:
            return lineEdit(in: text, selection: selection)
        case .link, .image:
            let start = self == .image ? "![" : "["
            let label = selected.isEmpty ? (self == .image ? "Image" : "Link") : selected
            let destination = self == .image ? "image.png" : "https://"
            return replace(start + label + "](" + destination + ")", offset: start.utf16.count + label.utf16.count + 2,
                           length: destination.utf16.count)
        case .table, .codeBlock, .divider:
            let eol = source.contains("\r\n") ? "\r\n" : "\n"
            func blockSpacing(_ adjacent: [Character]) -> String {
                guard adjacent.contains(where: { !$0.isNewline }) else { return "" }
                return String(repeating: eol, count: 2 - adjacent.prefix(while: \.isNewline).count)
            }
            let before = blockSpacing(Array(text.substring(to: selection.location).suffix(2).reversed()))
            let after = blockSpacing(Array(text.substring(from: NSMaxRange(selection)).prefix(2)))
            switch self {
            case .table:
                let label = selected.isEmpty ? "Column" : selected.replacingOccurrences(of: "|", with: "\\|").components(separatedBy: .newlines).joined(separator: " ")
                return replace(before + "| " + label + " | Column |" + eol + "| --- | --- |" + eol + "|  |  |" + after,
                               offset: before.utf16.count + 2, length: label.utf16.count)
            case .divider:
                let suffix = NSMaxRange(selection) == text.length ? eol : after
                return replace(before + "---" + suffix, offset: before.utf16.count + 3 + suffix.utf16.count)
            default:
                let fence = String(repeating: "`", count: max(3, longestBackticks(in: selected) + 1))
                let opening = before + fence + eol
                return replace(opening + selected + eol + fence + after, offset: opening.utf16.count, length: selection.length)
            }
        default:
            let mark: String
            switch self {
            case .bold: mark = "**"
            case .italic: mark = "*"
            case .underline: mark = "~"
            case .strikethrough: mark = "~~"
            case .highlight: mark = "=="
            case .code: mark = String(repeating: "`", count: longestBackticks(in: selected) + 1)
            default: return nil
            }
            if let edit = removeInlineStyle(in: source, selection: selection) { return edit }
            let n = mark.utf16.count
            if selection.location >= n, NSMaxRange(selection) + n <= text.length,
               text.substring(with: NSRange(location: selection.location - n, length: n)) == mark,
               text.substring(with: NSRange(location: NSMaxRange(selection), length: n)) == mark,
               !(self == .italic || self == .underline) || !hasDoubledDelimiter(mark, in: text, selection: selection) {
                return replace(selected, offset: 0, length: selection.length,
                               range: NSRange(location: selection.location - n, length: selection.length + n * 2))
            }
            let pad = self == .code && (selected.hasPrefix("`") || selected.hasSuffix("`")) ? " " : ""
            return replace(mark + pad + selected + pad + mark, offset: n + pad.utf16.count, length: selection.length)
        }
    }

    private func removeInlineStyle(in source: String, selection: NSRange) -> MarkdownEdit? {
        let expected: TextStyle
        switch self {
        case .bold: expected = .strong
        case .italic: expected = .emphasis
        case .underline: expected = .underline
        case .strikethrough: expected = .strike
        case .highlight: expected = .highlight
        case .code: expected = .code
        default: return nil
        }
        let page = MarkdownPage(source)
        for run in page.styles.reversed() where run.style == expected && selection.location >= run.range.location && NSMaxRange(selection) <= NSMaxRange(run.range) {
            let delimiters = page.markers.filter { $0.kind == .hidden && $0.reveal == run.range }
            guard let first = delimiters.first, let last = delimiters.last, first.range != last.range else { continue }
            let start = NSMaxRange(first.range), end = last.range.location
            guard selection == run.range || (selection.location == start && NSMaxRange(selection) == end) ||
                    (selection.length == 0 && selection.location >= start && selection.location <= end) else { continue }
            let body = (source as NSString).substring(with: NSRange(location: start, length: end - start))
            let after = selection.length == 0 ? NSRange(location: run.range.location + selection.location - start, length: 0)
                                             : NSRange(location: run.range.location, length: body.utf16.count)
            return MarkdownEdit(range: run.range, text: body, selection: after)
        }
        return nil
    }

    private func hasDoubledDelimiter(_ mark: String, in text: NSString, selection: NSRange) -> Bool {
        let end = NSMaxRange(selection)
        return selection.location >= 2 && end + 2 <= text.length &&
            text.substring(with: NSRange(location: selection.location - 2, length: 2)) == mark + mark &&
            text.substring(with: NSRange(location: end, length: 2)) == mark + mark
    }

    private func longestBackticks(in value: String) -> Int {
        var longest = 0, run = 0
        for char in value { run = char == "`" ? run + 1 : 0; longest = max(longest, run) }
        return longest
    }

    private func lineEdit(in text: NSString, selection: NSRange) -> MarkdownEdit {
        let range = text.lineRange(for: selection)
        let block = text.substring(with: range) as NSString
        var edits: [(start: Int, old: String, new: String)] = []
        var offset = 0
        repeat {
            let lineRange = block.lineRange(for: NSRange(location: offset, length: 0))
            let line = block.substring(with: lineRange) as NSString
            let indent = line.range(of: #"^[ \t]*"#, options: .regularExpression).length
            let marker = (line.substring(from: indent) as NSString).range(of:
                #"^(?:#{1,6}(?:[ \t]+|$)|>[ \t]?|(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?)"#, options: .regularExpression)
            let old = marker.location == NSNotFound ? "" : line.substring(with: NSRange(location: indent, length: marker.length))
            let prefix: String
            switch self {
            case .heading(let level): prefix = String(repeating: "#", count: min(6, max(1, level))) + " "
            case .bullet: prefix = "- "
            case .numbered: prefix = "\(edits.count + 1). "
            case .task: prefix = "- [ ] "
            case .quote: prefix = "> "
            default: prefix = ""
            }
            edits.append((offset + indent, old, prefix))
            offset = NSMaxRange(lineRange)
        } while offset < block.length
        let remove = edits.allSatisfy { entry in
            switch self {
            case .task: return entry.old.range(of: #"^[-+*] +\[[ xX]\] "#, options: .regularExpression) != nil
            case .bullet: return ["- ", "+ ", "* "].contains(entry.old)
            case .numbered: return entry.old.range(of: #"^\d+[.)] $"#, options: .regularExpression) != nil
            default: return entry.old == entry.new
            }
        }
        let result = NSMutableString(string: block)
        for edit in edits.reversed() {
            result.replaceCharacters(in: NSRange(location: edit.start, length: edit.old.utf16.count), with: remove ? "" : edit.new)
        }
        func mapped(_ position: Int) -> Int {
            var delta = 0
            for edit in edits {
                let start = range.location + edit.start
                if position < start { break }
                let length = remove ? 0 : edit.new.utf16.count
                if position <= start + edit.old.utf16.count { return start + delta + length }
                delta += length - edit.old.utf16.count
            }
            return position + delta
        }
        let start = mapped(selection.location)
        return MarkdownEdit(range: range, text: result as String, selection: NSRange(location: start, length: mapped(NSMaxRange(selection)) - start))
    }
}
