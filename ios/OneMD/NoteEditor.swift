import MarkdownEditing
import SwiftUI
import UIKit

struct NoteEditor: UIViewRepresentable {
    let model: NotebookModel

    func makeUIView(context: Context) -> NoteTextView {
        let view = NoteTextView()
        view.model = model
        view.delegate = context.coordinator
        view.accessibilityLabel = "Markdown note"
        view.backgroundColor = .systemBackground
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.alwaysBounceVertical = true
        view.textContainer.lineFragmentPadding = 0
        view.configureTypography()
        view.inputAccessoryView = view.makeFormattingToolbar()
        view.smartQuotesType = .no
        view.smartDashesType = .no
        model.editor = view
        if let frame = model.frame { view.display(frame, previous: nil) }
        return view
    }

    func updateUIView(_ view: NoteTextView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UITextViewDelegate {
        func textViewDidBeginEditing(_ textView: UITextView) {
            guard let view = textView as? NoteTextView else { return }
            view.model?.isEditing = true
            view.updateRevealedLines()
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard let view = textView as? NoteTextView else { return }
            view.model?.isEditing = false
            view.updateRevealedLines()
        }

        func textViewDidChange(_ textView: UITextView) {
            guard let view = textView as? NoteTextView else { return }
            view.model?.typed(view)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let view = textView as? NoteTextView else { return }
            view.updateRevealedLines()
            view.model?.moved(view)
        }
    }
}

final class NoteTextView: UITextView {
    weak var model: NotebookModel?
    private var peers: [PeerSelection] = []
    private var markers: [CAShapeLayer] = []
    private let markdownGlyphs = MarkdownGlyphs()
    private lazy var taskTap = UITapGestureRecognizer(target: self, action: #selector(toggleTask))
    private var stylingTask: Task<Void, Never>?
    override var undoManager: UndoManager? { nil }

    override var keyCommands: [UIKeyCommand]? {
        let bold = UIKeyCommand(input: "b", modifierFlags: .command, action: #selector(formatBold))
        let italic = UIKeyCommand(input: "i", modifierFlags: .command, action: #selector(formatItalic))
        bold.discoverabilityTitle = MarkdownCommand.bold.title
        italic.discoverabilityTitle = MarkdownCommand.italic.title
        bold.wantsPriorityOverSystemBehavior = true
        italic.wantsPriorityOverSystemBehavior = true
        return [bold, italic] + (super.keyCommands ?? [])
    }

    @objc private func formatBold() { model?.apply(.bold) }
    @objc private func formatItalic() { model?.apply(.italic) }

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
            if isFirstResponder && !switched { scheduleStyling(newText) }
            else { styleMarkdown(MarkdownPage(newText)) }
            textStorage.endEditing()
        }
        let start = min(Int(frame.selection.start), textStorage.length)
        let end = min(Int(frame.selection.end), textStorage.length)
        let range = NSRange(location: min(start, end), length: abs(end - start))
        if selectedRange != range { selectedRange = range }
        updateRevealedLines()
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
        layoutManager.delegate = markdownGlyphs
        addGestureRecognizer(taskTap)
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
        styleMarkdown(MarkdownPage(textStorage.string))
        setNeedsLayout()
    }

    private func scheduleStyling(_ source: String) {
        stylingTask?.cancel()
        markdownGlyphs.clearTasks()
        stylingTask = Task { [weak self] in
            guard let runs = await Self.parse(source), !Task.isCancelled, let self,
                  textStorage.string.utf8.elementsEqual(source.utf8) else { return }
            if markedTextRange != nil { needsTypeRefresh = true; return }
            applyStyles(runs.styles, markers: runs.markers)
        }
    }

    @concurrent private static func parse(_ source: String) async -> (styles: [StyledRange], markers: [SourceMarker])? {
        guard !Task.isCancelled else { return nil }
        let page = MarkdownPage(source)
        return (page.styles, page.markers)
    }

    private func styleMarkdown(_ page: MarkdownPage) {
        stylingTask?.cancel()
        applyStyles(page.styles, markers: page.markers)
    }

    private func applyStyles(_ styles: [StyledRange], markers: [SourceMarker]) {
        let range = NSRange(location: 0, length: textStorage.length)
        let body = bodyAttributes
        textStorage.beginEditing()
        for key: NSAttributedString.Key in [.underlineStyle, .strikethroughStyle, .backgroundColor, MarkdownGlyphs.attribute] {
            textStorage.removeAttribute(key, range: range)
        }
        textStorage.addAttributes(body, range: range)
        let bodyFont = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        let size = bodyFont.pointSize
        for run in styles {
            switch run.style {
            case .heading(let level):
                let style: UIFont.TextStyle = level == 1 ? .largeTitle : level == 2 ? .title2 : .headline
                let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style, compatibleWith: traitCollection)
                let font = UIFont(descriptor: descriptor.withSymbolicTraits(.traitBold) ?? descriptor, size: 0)
                let paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacing = font.pointSize * 0.28
                textStorage.addAttributes([.font: font, .paragraphStyle: paragraph], range: run.range)
            case .strong, .emphasis:
                textStorage.enumerateAttribute(.font, in: run.range) { font, range, _ in
                    guard let font = font as? UIFont else { return }
                    let descriptor = font.fontDescriptor
                    let trait: UIFontDescriptor.SymbolicTraits = run.style == .strong ? .traitBold : .traitItalic
                    if let adjusted = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(trait)) {
                        textStorage.addAttribute(.font, value: UIFont(descriptor: adjusted, size: 0), range: range)
                    }
                }
            case .underline, .link:
                textStorage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: run.range)
            case .strike:
                textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run.range)
            case .highlight, .tag:
                textStorage.addAttribute(.backgroundColor, value: UIColor.tertiarySystemFill, range: run.range)
            case .code, .codeBlock:
                textStorage.addAttributes([.font: UIFont.monospacedSystemFont(ofSize: size * 0.9, weight: .regular),
                                           .backgroundColor: UIColor.secondarySystemBackground], range: run.range)
            case .completed, .quote:
                textStorage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: run.range)
            default: break
            }
        }
        markdownGlyphs.mark(markers, in: textStorage, font: bodyFont)
        textStorage.endEditing()
        typingAttributes = body
    }

    func updateRevealedLines() {
        guard selectedRange.location <= textStorage.length, NSMaxRange(selectedRange) <= textStorage.length else { return }
        let range = isFirstResponder ? (textStorage.string as NSString).lineRange(for: selectedRange) : nil
        markdownGlyphs.reveal(range, in: layoutManager)
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === taskTap {
            return markedTextRange == nil && markdownGlyphs.task(at: recognizer.location(in: self), in: self) != nil
        }
        return super.gestureRecognizerShouldBegin(recognizer)
    }

    @objc private func toggleTask(_ sender: UITapGestureRecognizer) {
        guard let task = markdownGlyphs.task(at: sender.location(in: self), in: self),
              case .task(let checked) = task.kind, let notebook = model?.notebook,
              let frame = model?.frame, frame.text.utf8.elementsEqual(text.utf8) else { return }
        let range = NSRange(location: NSMaxRange(task.range) - 2, length: 1)
        let updated = (frame.text as NSString).replacingCharacters(in: range, with: checked ? " " : "x")
        model?.show(notebook.edit(text: updated, selection: selection))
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
