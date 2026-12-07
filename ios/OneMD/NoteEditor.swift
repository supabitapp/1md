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
        view.textContainerInset = UIEdgeInsets(top: 18, left: 17, bottom: 30, right: 17)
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

    private func styleParagraphs(around edit: NSRange) {
        let source = textStorage.string as NSString
        let affected = source.paragraphRange(for: edit)
        let body = UIFont.preferredFont(forTextStyle: .body)
        textStorage.addAttributes([.font: body, .foregroundColor: UIColor.label], range: affected)
        var offset = affected.location
        while offset < NSMaxRange(affected) {
            let line = source.paragraphRange(for: NSRange(location: offset, length: 0))
            let raw = source.substring(with: line)
            let hashes = raw.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), raw.dropFirst(hashes).first == " " {
                let font = UIFont.preferredFont(forTextStyle: hashes == 1 ? .title2 : .headline)
                textStorage.addAttribute(.font, value: font, range: line)
            }
            offset = NSMaxRange(line)
        }
        typingAttributes = [.font: body, .foregroundColor: UIColor.label]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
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
