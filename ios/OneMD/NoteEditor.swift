import SwiftUI
import UIKit

struct NoteEditor: UIViewRepresentable {
    let model: NotebookModel

    func makeUIView(context: Context) -> NoteTextView {
        let view = NoteTextView()
        view.model = model
        view.delegate = context.coordinator
        view.accessibilityLabel = "Markdown note"
        view.backgroundColor = UIColor(named: "LaunchBackground") ?? .systemBackground
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.alwaysBounceVertical = true
        view.textContainer.lineFragmentPadding = 0
        view.tintColor = NotebookStyle.ink
        view.configureTypography()
        view.smartQuotesType = .no
        view.smartDashesType = .no
        model.editor = view
        if let frame = model.frame { view.display(frame, previous: nil) }
        return view
    }

    func updateUIView(_ view: NoteTextView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UITextViewDelegate {
        func textViewDidChange(_ textView: UITextView) {
            guard let view = textView as? NoteTextView else { return }
            view.model?.typed(view)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let view = textView as? NoteTextView else { return }
            view.model?.moved(view)
        }
    }
}

final class NoteTextView: UITextView {
    weak var model: NotebookModel?
    private var peers: [PeerSelection] = []
    private var markers: [CAShapeLayer] = []
    override var undoManager: UndoManager? { nil }

    var selection: Selection {
        Selection(start: UInt32(clamping: selectedRange.location), end: UInt32(clamping: NSMaxRange(selectedRange)))
    }

    override func unmarkText() {
        super.unmarkText()
        if needsTypeRefresh { refreshType() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            model?.typed(self)
        }
    }

    func display(_ frame: EditorFrame, previous: EditorFrame?) {
        let switched = previous?.note != frame.note
        let newText = frame.text
        let current = text ?? ""
        let oldText = previous?.text ?? ""
        let remote = !current.utf8.elementsEqual(newText.utf8)
        if remote || !oldText.utf8.elementsEqual(newText.utf8) {
            let edit = Self.difference(from: remote ? current : oldText, to: newText)
            textStorage.beginEditing()
            if remote { textStorage.replaceCharacters(in: edit.range, with: edit.insert) }
            styleParagraphs(around: NSRange(location: edit.range.location, length: edit.insert.utf16.count))
            textStorage.endEditing()
        }
        let start = min(Int(frame.selection.start), textStorage.length)
        let end = min(Int(frame.selection.end), textStorage.length)
        let range = NSRange(location: min(start, end), length: abs(end - start))
        if selectedRange != range { selectedRange = range }
        if switched { setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: false) }
        peers = frame.peers
        setNeedsLayout()
    }

    static func difference(from old: String, to new: String) -> (range: NSRange, insert: String) {
        let a = old.unicodeScalars, b = new.unicodeScalars
        var left = a.startIndex, right = b.startIndex
        while left < a.endIndex, right < b.endIndex, a[left] == b[right] {
            a.formIndex(after: &left)
            b.formIndex(after: &right)
        }
        var aEnd = a.endIndex, bEnd = b.endIndex
        while left < aEnd, right < bEnd {
            let x = a.index(before: aEnd), y = b.index(before: bEnd)
            guard a[x] == b[y] else { break }
            aEnd = x
            bEnd = y
        }
        return (NSRange(left..<aEnd, in: old), String(b[right..<bEnd]))
    }

    private let placeholder = UILabel()
    private var needsTypeRefresh = false

    func configureTypography() {
        placeholder.text = "Start writing…"
        placeholder.textColor = .secondaryLabel
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false
        addSubview(placeholder)
        refreshType()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) {
            (view: NoteTextView, _) in view.refreshType()
        }
    }

    private var bodyAttributes: [NSAttributedString.Key: Any] {
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = font.pointSize * 0.20
        paragraph.paragraphSpacing = font.pointSize * 0.18
        return [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
    }

    private func refreshType() {
        needsTypeRefresh = markedTextRange != nil
        guard !needsTypeRefresh else { return }
        placeholder.font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        placeholder.sizeToFit()
        styleParagraphs(around: NSRange(location: 0, length: textStorage.length))
        setNeedsLayout()
    }

    private func styleParagraphs(around edit: NSRange) {
        let source = textStorage.string as NSString
        let affected = source.paragraphRange(for: edit)
        let body = bodyAttributes
        textStorage.addAttributes(body, range: affected)
        var offset = affected.location
        while offset < NSMaxRange(affected) {
            let line = source.paragraphRange(for: NSRange(location: offset, length: 0))
            let raw = source.substring(with: line)
            let hashes = raw.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), raw.dropFirst(hashes).first == " " {
                let style: UIFont.TextStyle = hashes == 1 ? .largeTitle : hashes == 2 ? .title2 : .headline
                let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style, compatibleWith: traitCollection)
                let serif = descriptor.withDesign(.serif) ?? descriptor
                let font = UIFont(descriptor: serif.withSymbolicTraits(.traitBold) ?? serif, size: 0)
                let paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacing = font.pointSize * 0.28
                textStorage.addAttributes([.font: font, .paragraphStyle: paragraph], range: line)
                textStorage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel,
                                         range: NSRange(location: offset, length: hashes))
            }
            offset = NSMaxRange(line)
        }
        typingAttributes = body
    }

    override func layoutSubviews() {
        let margin = max(22, (bounds.width - 650) / 2)
        let inset = UIEdgeInsets(top: 28, left: margin, bottom: 36, right: margin)
        if textContainerInset != inset { textContainerInset = inset }
        super.layoutSubviews()
        placeholder.frame.origin = CGPoint(x: margin, y: inset.top)
        placeholder.isHidden = textStorage.length > 0
        markers.forEach { $0.removeFromSuperlayer() }
        markers.removeAll(keepingCapacity: true)
        let colors: [UIColor] = [.systemTeal, .systemPink, .systemOrange, .systemIndigo, .systemGreen]
        for peer in peers {
            let a = Int(peer.selection.start), b = Int(peer.selection.end)
            guard let start = position(from: beginningOfDocument, offset: min(a,b)),
                  let end = position(from: beginningOfDocument, offset: max(a,b)),
                  let head = position(from: beginningOfDocument, offset: b) else { continue }
            let color = colors[Int(peer.color) % colors.count]
            if a != b, let range = textRange(from: start, to: end) {
                let path = UIBezierPath()
                for rect in selectionRects(for: range) { path.append(UIBezierPath(rect: rect.rect)) }
                marker(path, color.withAlphaComponent(0.18))
            }
            var rect = caretRect(for: head)
            rect.size.width = 2
            marker(UIBezierPath(rect: rect), color)
        }
    }

    private func marker(_ path: UIBezierPath, _ color: UIColor) {
        let marker = CAShapeLayer()
        marker.path = path.cgPath
        marker.fillColor = color.cgColor
        layer.addSublayer(marker)
        markers.append(marker)
    }
}
