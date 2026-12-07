import Foundation

public struct DisplayMarker: Equatable {
    public let original: SourceMarker
    public let display: NSRange
}

public struct Projection {
    public let page: MarkdownPage
    public let text: String
    public let markers: [DisplayMarker]

    public init(_ page: MarkdownPage, selection: NSRange? = nil, showSource: Bool = false) {
        self.page = page
        let raw = page.source as NSString
        var end = 0
        let result = NSMutableString(capacity: raw.length)
        var placed: [DisplayMarker] = []
        for token in page.markers where !showSource && token.range.location >= end {
            if let context = token.reveal, let selection,
               selection.location >= context.location && selection.location <= NSMaxRange(context) { continue }
            result.append(raw.substring(with: NSRange(location: end, length: token.range.location - end)))
            let displayStart = result.length
            switch token.kind {
            case .hidden: break
            case .literal(let value): result.append(value)
            default: result.append("\u{fffc}")
            }
            placed.append(DisplayMarker(original: token, display: NSRange(location: displayStart, length: result.length - displayStart)))
            end = NSMaxRange(token.range)
        }
        result.append(raw.substring(from: end))
        text = result as String
        markers = placed
    }

    public func displayed(_ position: Int) -> Int {
        guard let item = lastMarker(where: { $0.original.range.location <= position }) else { return position }
        if position < NSMaxRange(item.original.range) { return item.display.location }
        return NSMaxRange(item.display) + position - NSMaxRange(item.original.range)
    }

    public func original(_ position: Int, trailing: Bool = true) -> Int {
        guard let item = lastMarker(where: { trailing ? $0.display.location <= position : $0.display.location < position })
        else { return position }
        if position < NSMaxRange(item.display) { return item.original.range.location }
        return NSMaxRange(item.original.range) + position - NSMaxRange(item.display)
    }

    private func lastMarker(where precedes: (DisplayMarker) -> Bool) -> DisplayMarker? {
        var low = 0, high = markers.count
        while low < high {
            let mid = low + (high - low) / 2
            if precedes(markers[mid]) { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? markers[low - 1] : nil
    }

    public func sourceRange(_ visible: NSRange) -> NSRange {
        if visible.length > 0, visible.location == 0, NSMaxRange(visible) == text.utf16.count {
            return NSRange(location: 0, length: page.source.utf16.count)
        }
        let a = original(visible.location)
        let b = visible.length == 0 ? a : original(NSMaxRange(visible), trailing: false)
        return NSRange(location: a, length: max(0, b - a))
    }

    public func displayRange(_ source: NSRange) -> NSRange {
        let a = displayed(source.location)
        return NSRange(location: a, length: displayed(NSMaxRange(source)) - a)
    }
}
