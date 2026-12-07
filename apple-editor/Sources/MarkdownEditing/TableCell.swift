import Foundation
import Markdown

public struct TableCell: Equatable, Sendable {
    public private(set) var text = ""
    public private(set) var styles: [StyledRange] = []

    init(_ node: any Markup) {
        for child in node.children { append(child) }
    }

    private mutating func append(_ node: any Markup) {
        let start = text.utf16.count
        if node.childCount == 0 {
            text += (node as? InlineCode)?.code ?? (node as? InlineMarkup)?.plainText ?? ""
        } else {
            for child in node.children { append(child) }
        }
        let style: TextStyle
        switch node {
        case is Strong: style = .strong
        case is Emphasis: style = .emphasis
        case is InlineCode: style = .code
        case is Strikethrough: style = .strike
        case let link as Link: style = .link(link.destination ?? "")
        default: return
        }
        styles.append(StyledRange(range: NSRange(location: start, length: text.utf16.count - start), style: style))
    }
}
