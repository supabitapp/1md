import Foundation
import Markdown

public enum TextStyle: Equatable, Sendable {
    case heading(Int), strong, emphasis, strike, underline, highlight, footnote, code, codeBlock, syntax(String), listItem, completed, quote, link(String), tag
}

public struct StyledRange: Equatable, Sendable {
    public let range: NSRange
    public let style: TextStyle
}

public enum Marker: Equatable, Sendable {
    case hidden, literal(String), bullet, quoteBar, formula(String, block: Bool), diagram(String), task(Bool), rule, table([[TableCell]], [Alignment]), image(String, String)
    public enum Alignment: Equatable, Sendable { case left, center, right }
}

public struct SourceMarker: Equatable, Sendable {
    public let range: NSRange
    public let kind: Marker
    let reveal: NSRange?
}

public struct DocumentHeading: Identifiable {
    public let title: String
    public let level: Int
    public let range: NSRange
    public let textStart: Int
    public var id: Int { range.location }
}

public struct MarkdownPage {
    public private(set) var headings: [DocumentHeading] = []
    public let source: String
    public private(set) var styles: [StyledRange] = []
    public private(set) var markers: [SourceMarker] = []
    private(set) var listPrefixes: [Int: NSRange] = [:]
    private let text: NSString
    private let lines: [Int]
    private let byteOffsets: [Int]

    public init(_ source: String) {
        self.source = source
        text = source as NSString
        var offsets = [0]
        var starts = [0]
        var units = 0
        var previous: Unicode.Scalar?
        for scalar in source.unicodeScalars {
            offsets.append(contentsOf: repeatElement(units, count: scalar.utf8.count - 1))
            units += scalar.utf16.count
            offsets.append(units)
            if scalar == "\n", previous == "\r" { starts.removeLast() }
            if scalar == "\n" || scalar == "\r" { starts.append(offsets.count - 1) }
            previous = scalar
        }
        byteOffsets = offsets
        lines = starts
        walk(Document(parsing: source))
        markers.sort { ($0.range.location, -$0.range.length) < ($1.range.location, -$1.range.length) }
    }

    private func offset(_ location: SourceLocation) -> Int? {
        guard location.line > 0, location.line <= lines.count, location.column > 0 else { return nil }
        let byte = lines[location.line - 1] + location.column - 1
        return byteOffsets.indices.contains(byte) ? byteOffsets[byte] : nil
    }

    private func range(_ node: any Markup) -> NSRange? {
        guard let span = node.range, let start = offset(span.lowerBound), let end = offset(span.upperBound),
              end >= start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    private mutating func mark(_ span: NSRange, _ kind: Marker, reveal: NSRange?) {
        if span.length > 0 { markers.append(SourceMarker(range: span, kind: kind, reveal: reveal)) }
    }

    private mutating func style(_ span: NSRange, _ value: TextStyle) {
        styles.append(StyledRange(range: span, style: value))
    }

    private mutating func delimiters(_ span: NSRange, inner: NSRange) {
        guard inner.location >= span.location, NSMaxRange(inner) <= NSMaxRange(span) else { return }
        mark(NSRange(location: span.location, length: inner.location - span.location), .hidden, reveal: span)
        mark(NSRange(location: NSMaxRange(inner), length: NSMaxRange(span) - NSMaxRange(inner)), .hidden, reveal: span)
    }

    private mutating func walk(_ node: any Markup) {
        if let span = range(node), span.length > 0 { inspect(node, span) }
        for child in node.children { walk(child) }
    }

    private mutating func inspect(_ node: any Markup, _ span: NSRange) {
        let raw = text.substring(with: span) as NSString
        let childRanges = node.children.compactMap { range($0) }
        let content = childRanges.first.flatMap { first in childRanges.last.map { NSUnionRange(first, $0) } }
        switch node {
        case let heading as Heading:
            headings.append(DocumentHeading(title: heading.plainText, level: heading.level, range: span,
                                            textStart: content?.location ?? NSMaxRange(span)))
            style(span, .heading(heading.level))
            if let content { delimiters(span, inner: content) }
        case is Strong, is Emphasis, is Strikethrough:
            if node is Strong { style(span, .strong) }
            else if node is Emphasis { style(span, .emphasis) }
            else { style(span, raw.hasPrefix("~~") ? .strike : .underline) }
            if let content { delimiters(span, inner: content) }
        case let link as Link:
            style(span, .link(link.destination ?? ""))
            if let content { delimiters(span, inner: content) }
        case let image as Markdown.Image:
            mark(span, .image(image.source ?? "", image.plainText), reveal: span)
        case let table as Table:
            let rows = [table.head.children.map(TableCell.init)] +
                table.body.children.map { $0.children.map(TableCell.init) }
            let alignment: [Marker.Alignment] = table.columnAlignments.map {
                switch $0 { case .right: .right; case .center: .center; default: .left }
            }
            mark(span, .table(rows, alignment), reveal: span)
        case is ThematicBreak:
            mark(span, .rule, reveal: span)
        case let item as ListItem:
            if let paragraph = childRanges.first { style(paragraph, .listItem) }
            let line = text.lineRange(for: NSRange(location: span.location, length: 0))
            let lineText = text.substring(with: NSRange(location: span.location, length: NSMaxRange(line) - span.location)) as NSString
            let first = lineText.range(of: #"^([-+*]|\d+[.)])([ \t]+)(?:\[([xX ])\](?=[ \t]|$))?"#,
                                  options: .regularExpression)
            guard first.location == 0 else { return }
            let before = NSRange(location: line.location, length: span.location - line.location)
            if text.substring(with: before).trimmingCharacters(in: .whitespaces).isEmpty {
                var end = span.location + first.length
                while end < NSMaxRange(line), [9, 32].contains(text.character(at: end)) { end += 1 }
                listPrefixes[line.location] = NSRange(location: line.location, length: end - line.location)
            }
            if let checked = item.checkbox, lineText.substring(with: first).hasSuffix("]") {
                if checked == .checked, let paragraph = childRanges.first { style(paragraph, .completed) }
                mark(NSRange(location: span.location, length: first.length), .task(checked == .checked), reveal: nil)
            } else if item.parent is UnorderedList {
                mark(NSRange(location: span.location, length: 1), .bullet, reveal: nil)
            }
        case is InlineCode:
            style(span, .code)
            let count = (raw as String).prefix { $0 == "`" }.count
            if count > 0, raw.length >= 2 * count {
                delimiters(span, inner: NSRange(location: span.location + count, length: raw.length - 2 * count))
            }
        case let block as CodeBlock:
            let language = block.language?.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            if language.lowercased() == "mermaid" {
                mark(span, .diagram(block.code), reveal: span)
                return
            }
            style(span, .codeBlock)
            let first = raw.range(of: #"^[ \t]{0,3}(`{3,}|~{3,})[^\r\n]*(?:\r\n|\r|\n)"#, options: .regularExpression)
            if first.location == 0 {
                mark(NSRange(location: span.location, length: first.length), .hidden, reveal: span)
                let opening = raw.substring(with: first).drop(while: { $0 == " " || $0 == "\t" })
                let delimiter = opening.prefix(while: { $0 == opening.first })
                let close = #"(?:\r\n|\r|\n)[ \t]{0,3}"# + String(delimiter) + String(delimiter.prefix(1)) + #"*[ \t]*\z"#
                let last = raw.range(of: close, options: .regularExpression)
                let bodyEnd = last.location == NSNotFound ? raw.length : last.location
                if last.location != NSNotFound {
                    let start = max(last.location, first.length)
                    mark(NSRange(location: span.location + start, length: raw.length - start), .hidden, reveal: span)
                }
                if bodyEnd > first.length, !language.isEmpty {
                    style(NSRange(location: span.location + first.length, length: bodyEnd - first.length), .syntax(language))
                }
            }
        case is BlockQuote:
            style(span, .quote)
            for match in Self.quotePrefix.matches(in: source, range: span) {
                mark(match.range(at: 1), .quoteBar, reveal: span)
            }
        case is Paragraph:
            inlineHTML(in: node)
            let protected = node.children.flatMap { protectedRanges($0) }
            for match in Self.formula.matches(in: source, range: span) {
                guard !protected.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { continue }
                let group = (1...3).first { match.range(at: $0).location != NSNotFound }
                if let group {
                    mark(match.range, .formula(text.substring(with: match.range(at: group)), block: group == 1), reveal: match.range)
                }
            }
        case is Markdown.Text:
            inlineExtensions(in: span)
        default: break
        }
    }

    private func protectedRanges(_ node: any Markup) -> [NSRange] {
        if node is InlineCode || node is Link || node is Markdown.Image || node is InlineHTML {
            return range(node).map { [$0] } ?? []
        }
        return node.children.flatMap { protectedRanges($0) }
    }

    private static let quotePrefix = try! NSRegularExpression(pattern: #"(?m)^[ \t]{0,3}(> ?)"#)
    private static let formula = try! NSRegularExpression(pattern:
        #"(?<![\\$])(?:\$\$([\s\S]+?)\$\$|\$\(([^\r\n]+?)\)\$|\$(?![\s$])([^$\r\n]+?)(?<!\s)\$(?![\d$]))"#)

    private mutating func inlineHTML(in node: any Markup) {
        let formats: [String: TextStyle] = ["u": .underline, "i": .emphasis, "em": .emphasis, "b": .strong,
                                            "strong": .strong, "del": .strike, "s": .strike, "mark": .highlight, "code": .code]
        var open: [(name: String, range: NSRange)] = []
        for tag in node.children.compactMap({ $0 as? InlineHTML }) {
            guard let span = range(tag) else { continue }
            let raw = text.substring(with: span).lowercased()
            let name = raw.trimmingCharacters(in: CharacterSet(charactersIn: "</>"))
            guard let format = formats[name] else { continue }
            if raw == "<" + name + ">" { open.append((name, span)) }
            if raw == "</" + name + ">", let previous = open.last, previous.name == name {
                open.removeLast()
                let entire = NSUnionRange(previous.range, span)
                style(entire, format)
                mark(previous.range, .hidden, reveal: entire)
                mark(span, .hidden, reveal: entire)
            }
        }
    }

    private static let literal = try! NSRegularExpression(pattern:
        #"\\[!-/:-@\[-`{-~]|&(?:[A-Za-z][A-Za-z0-9]{1,31}|#[0-9]{1,7}|#[xX][0-9A-Fa-f]{1,6});"#)

    private static let extensions: [(NSRegularExpression, TextStyle, Int)] = [
        (#"(?<!\\)==([^=\r\n]+)=="#, TextStyle.highlight, 2),
        (#"(?<![~\\])~([^~\r\n]+)~(?!~)"#, .underline, 1),
        (#"(?<!\\)\[\^([^\]\r\n]+)\]"#, .footnote, 2),
        (#"(?<!\\)\[\[([^\]\r\n]+)\]\]"#, .link(""), 2),
        (#"(?<!\S)#[\p{L}\p{N}][\p{L}\p{N}_/-]*"#, .tag, 0)
    ].compactMap { pattern, style, count in
        (try? NSRegularExpression(pattern: pattern)).map { ($0, style, count) }
    }

    private mutating func inlineExtensions(in span: NSRange) {
        for match in Self.literal.matches(in: source, range: span) {
            let raw = text.substring(with: match.range)
            if raw.hasPrefix("\\") {
                mark(match.range, .literal(String(raw.dropFirst())), reveal: match.range)
            } else if let value = (Document(parsing: "x" + raw + "x").child(at: 0) as? Paragraph)?.plainText {
                let decoded = String(value.dropFirst().dropLast())
                if raw != decoded { mark(match.range, .literal(decoded), reveal: match.range) }
            }
        }
        for (regex, format, width) in Self.extensions {
            for match in regex.matches(in: source, range: span) {
                style(match.range, format)
                if width > 0 { delimiters(match.range, inner: match.range(at: 1)) }
            }
        }
    }
}
