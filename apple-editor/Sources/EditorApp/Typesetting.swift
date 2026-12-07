import AppKit
import MarkdownEditing
import ImageIO

@MainActor
enum Typesetting {
    static let body = NSFont.systemFont(ofSize: 15)
    static let ink = EditorPalette.ink

    static func render(_ projection: Projection, width: CGFloat, file: URL?, illustrations: Illustrations, dark: Bool) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.5
        let result = NSMutableAttributedString(string: projection.text, attributes: [
            .font: body, .foregroundColor: ink, .paragraphStyle: paragraph
        ])
        for run in projection.page.styles {
            let range = projection.displayRange(run.range)
            apply(run.style, to: result, range: range, paragraph: paragraph)
        }
        for marker in projection.markers where marker.display.length > 0 {
            let attachment = NSTextAttachment()
            let graphic: NSImage
            let kind = marker.original.kind
            switch kind {
            case .bullet, .quoteBar, .task:
                graphic = listMarker(kind)
                result.addAttribute(.baselineOffset, value: -3, range: marker.display)
            case .formula(let source, let block):
                if block { center(marker.display, in: result) }
                graphic = illustrations.image(kind: block ? "block" : "inline", source: source, width: width, dark: dark) ?? badge(source)
            case .diagram(let source):
                center(marker.display, in: result)
                graphic = illustrations.image(kind: "diagram", source: source, width: width, dark: dark) ?? badge(source)
            case .rule:
                graphic = NSImage(size: NSSize(width: width, height: 12), flipped: false) { rect in
                    EditorPalette.line.setFill()
                    NSBezierPath(rect: NSRect(x: 0, y: rect.midY, width: rect.width, height: 1)).fill()
                    return true
                }
            case .table(let rows, let alignment):
                let layout = NSMutableParagraphStyle()
                layout.paragraphSpacingBefore = 6
                layout.paragraphSpacing = 21
                result.addAttribute(.paragraphStyle, value: layout, range: marker.display)
                graphic = table(rows, alignment: alignment, width: width)
            case .image(let path, let label):
                let url = URL(string: path, relativeTo: file)?.absoluteURL
                if let url, url.isFileURL {
                    graphic = image(url: url, width: width) ?? fileCard(url, label: label, width: width)
                } else {
                    graphic = badge(label.isEmpty ? path : label)
                }
            default: continue
            }
            let cell = NSTextAttachmentCell(imageCell: graphic)
            attachment.attachmentCell = cell
            result.addAttribute(.attachment, value: attachment, range: marker.display)
        }
        return result
    }

    private static func center(_ range: NSRange, in text: NSMutableAttributedString) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.tailIndent = -28
        paragraph.paragraphSpacingBefore = 18
        paragraph.paragraphSpacing = 12
        paragraph.lineHeightMultiple = 1.5
        text.addAttribute(.paragraphStyle, value: paragraph, range: range)
    }

    private static func apply(_ format: TextStyle, to result: NSMutableAttributedString, range: NSRange,
                              paragraph: NSParagraphStyle) {
        guard range.length > 0 else { return }
        switch format {
        case .heading(let level):
            let power = [5, 3, 1, 0, 0, 0][max(0, min(5, level - 1))]
            let size = floor(15 * pow(1.125, CGFloat(power)))
            let headingSize = size + (level < 3 ? 3 : 0)
            let font = NSFont(name: "AvenirNext-DemiBold", size: headingSize) ?? NSFont.boldSystemFont(ofSize: headingSize)
            let style = NSMutableParagraphStyle()
            style.lineHeightMultiple = 1.4
            style.paragraphSpacingBefore = size * 0.5
            style.paragraphSpacing = max(0, size * 0.3 - 5)
            result.addAttributes([.font: font, .kern: 0.12, .paragraphStyle: style], range: range)
            if level == 1 {
                let string = result.string as NSString
                let next = NSMaxRange(string.lineRange(for: range))
                if next < string.length, [10, 13].contains(string.character(at: next)) {
                    let gap = NSMutableParagraphStyle()
                    gap.minimumLineHeight = 16
                    gap.maximumLineHeight = 16
                    result.addAttribute(.paragraphStyle, value: gap, range: string.lineRange(for: NSRange(location: next, length: 0)))
                }
            }
        case .strong, .emphasis:
            result.enumerateAttribute(.font, in: range) { value, part, _ in
                let trait: NSFontTraitMask = format == .strong ? .boldFontMask : .italicFontMask
                result.addAttribute(.font, value: NSFontManager.shared.convert(value as? NSFont ?? body, toHaveTrait: trait), range: part)
            }
        case .strike: result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .underline: result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .footnote:
            result.addAttributes([.superscript: 1, .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.linkColor], range: range)
        case .highlight: result.addAttribute(.inlineFill, value: EditorPalette.highlight, range: range)
        case .code, .codeBlock:
            result.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                                  format == .codeBlock ? .blockFill : .inlineFill: EditorPalette.fill], range: range)
            if format == .codeBlock {
                let style = NSMutableParagraphStyle()
                style.setParagraphStyle(paragraph)
                style.headIndent = 15
                style.firstLineHeadIndent = 15
                result.addAttribute(.paragraphStyle, value: style, range: range)
                let text = result.string as NSString
                for index in Set([range.location, NSMaxRange(range) - 1]) {
                    let line = NSIntersectionRange(text.paragraphRange(for: NSRange(location: index, length: 0)), range)
                    let edge = NSMutableParagraphStyle()
                    edge.setParagraphStyle(style)
                    if line.location == range.location { edge.paragraphSpacingBefore = 19 }
                    if NSMaxRange(line) == NSMaxRange(range) { edge.paragraphSpacing = 19 }
                    result.addAttribute(.paragraphStyle, value: edge, range: line)
                }
            }
        case .syntax(let language): CodeColors.apply(language, to: result, range: range)
        case .quote:
            let style = NSMutableParagraphStyle()
            style.setParagraphStyle(paragraph)
            style.headIndent = 33
            result.addAttribute(.paragraphStyle, value: style, range: range)
        case .listItem:
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = 27
            style.maximumLineHeight = 27
            style.headIndent = 33
            let line = (result.string as NSString).paragraphRange(for: range)
            result.addAttribute(.paragraphStyle, value: style, range: line)
        case .completed: result.addAttribute(.foregroundColor, value: EditorPalette.secondary, range: range)
        case .link(let destination):
            result.addAttributes([.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue], range: range)
            if let url = URL(string: destination), ["https","http","mailto"].contains(url.scheme?.lowercased()) {
                result.addAttribute(.link, value: url, range: range)
            }
        case .tag: result.addAttribute(.inlineFill, value: EditorPalette.fill, range: range)
        }
    }

    private static func listMarker(_ kind: Marker) -> NSImage {
        let image = NSImage(size: NSSize(width: kind == .quoteBar ? 33 : 28, height: 18), flipped: false) { _ in
            switch kind {
            case .bullet:
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: 8, y: 6, width: 6, height: 6)).fill()
            case .quoteBar:
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: 9, y: 0, width: 4, height: 18), xRadius: 2, yRadius: 2).fill()
            case .task(let checked):
                (checked ? EditorPalette.line : EditorPalette.secondary).setStroke()
                let outline = NSBezierPath(roundedRect: NSRect(x: 2, y: 0.75, width: 16.5, height: 16.5), xRadius: 4, yRadius: 4)
                outline.lineWidth = 1.3
                outline.stroke()
                if checked {
                    EditorPalette.secondary.setStroke()
                    let mark = NSBezierPath()
                    mark.move(to: NSPoint(x: 6, y: 8.5))
                    mark.line(to: NSPoint(x: 9, y: 5.5))
                    mark.line(to: NSPoint(x: 15, y: 12))
                    mark.lineWidth = 1.5
                    mark.lineCapStyle = .round
                    mark.stroke()
                }
            default: break
            }
            return true
        }
        switch kind {
        case .task(let checked): image.accessibilityDescription = checked ? "Completed task" : "Incomplete task"
        case .bullet: image.accessibilityDescription = "List item"
        default: image.accessibilityDescription = "Quotation"
        }
        return image
    }

    private static func image(url: URL, width: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(width * 2)
              ] as CFDictionary) else { return nil }
        let w = min(width, CGFloat(bitmap.width))
        return NSImage(cgImage: bitmap, size: NSSize(width: w, height: w * CGFloat(bitmap.height) / CGFloat(bitmap.width)))
    }

    private static func fileCard(_ url: URL, label: String, width: CGFloat) -> NSImage {
        guard let details = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
              details.isRegularFile == true else { return badge(label.isEmpty ? url.lastPathComponent : label) }
        let name = url.deletingPathExtension().lastPathComponent
        let title = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: ink])
        var metadata = [url.pathExtension.uppercased()]
        if let bytes = details.fileSize { metadata.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
        if let modified = details.contentModificationDate { metadata.append(modified.formatted(date: .abbreviated, time: .omitted)) }
        let detail = NSAttributedString(string: metadata.joined(separator: "  ·  "), attributes: [.font: body, .foregroundColor: EditorPalette.secondary])
        let image = NSImage(size: NSSize(width: min(width, max(title.size().width, detail.size().width) + 24), height: 58), flipped: true) { rect in
            EditorPalette.fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            title.draw(at: NSPoint(x: 12, y: 7))
            detail.draw(at: NSPoint(x: 12, y: 31))
            return true
        }
        image.accessibilityDescription = title.string + ", " + detail.string
        return image
    }

    static func badge(_ text: String) -> NSImage {
        let label = NSAttributedString(string: text, attributes: [.font: body, .foregroundColor: EditorPalette.secondary])
        return NSImage(size: NSSize(width: min(400, label.size().width + 12), height: 24), flipped: false) { rect in
            EditorPalette.fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            label.draw(at: NSPoint(x: 6, y: 3))
            return true
        }
    }

    private static func table(_ rows: [[TableCell]], alignment: [Marker.Alignment], width: CGFloat) -> NSImage {
        let cols = rows.map(\.count).max() ?? 1
        let contents = rows.enumerated().map { index, row in
            row.enumerated().map { col, value in
                let p = NSMutableParagraphStyle()
                if col < alignment.count {
                    p.alignment = alignment[col] == .right ? .right : alignment[col] == .center ? .center : .left
                }
                let label = NSMutableAttributedString(string: value.text, attributes: [
                    .font: index == 0 ? NSFont.boldSystemFont(ofSize: 15) : body,
                    .foregroundColor: ink, .paragraphStyle: p
                ])
                for run in value.styles { apply(run.style, to: label, range: run.range, paragraph: p) }
                return NSAttributedString(attributedString: label)
            }
        }
        let naturalWidths = (0..<cols).map { col in
            ceil(contents.compactMap { row in row.indices.contains(col) ? row[col].size().width : nil }.max() ?? 0) + 29
        }
        let scale = min(1, width / max(1, naturalWidths.reduce(0, +)))
        let widths = naturalWidths.map { $0 * scale }
        let heights = contents.map { row in
            ceil(row.enumerated().map { col, cell in
                cell.boundingRect(with: NSSize(width: max(1, widths[col] - 28), height: .greatestFiniteMagnitude),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading]).height
            }.max() ?? 18) + 21
        }
        let size = NSSize(width: widths.reduce(0, +), height: heights.reduce(0, +))
        return NSImage(size: size, flipped: true) { area in
            let outline = NSBezierPath(roundedRect: area.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            outline.addClip()
            var y: CGFloat = 0
            for (r, row) in contents.enumerated() {
                var x: CGFloat = 0
                for (c, cell) in row.enumerated() {
                    let rect = NSRect(x: x, y: y, width: widths[c], height: heights[r])
                    if r.isMultiple(of: 2) { EditorPalette.fill.setFill(); NSBezierPath(rect: rect).fill() }
                    EditorPalette.line.setFill()
                    if c > 0 { NSBezierPath(rect: NSRect(x: x, y: y, width: 1, height: rect.height)).fill() }
                    cell.draw(with: rect.insetBy(dx: 14, dy: 10), options: [.usesLineFragmentOrigin, .usesFontLeading])
                    x += rect.width
                }
                y += heights[r]
            }
            EditorPalette.line.setStroke()
            outline.stroke()
            return true
        }
    }
}
