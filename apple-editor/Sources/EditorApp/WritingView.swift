import AppKit
import MarkdownEditing

@MainActor
final class WritingView: NSTextView, NSTextViewDelegate {
    weak var note: NoteDocument?
    private let illustrations = Illustrations()
    var documentChanged: (() -> Void)?
    var headings: [DocumentHeading] { page.headings }

    @objc func formatBold(_ sender: Any?) { apply(.bold) }
    @objc func formatItalic(_ sender: Any?) { apply(.italic) }

    func apply(_ command: MarkdownCommand) {
        window?.makeFirstResponder(self)
        if hasMarkedText() { unmarkText() }
        let selection = projection.sourceRange(selectedRange())
        guard let edit = command.edit(in: page.source, selection: selection) else { return }
        note?.replace(edit.range, with: edit.text, selection: edit.selection)
        scrollRangeToVisible(selectedRange())
    }

    func jump(_ heading: DocumentHeading) {
        window?.makeFirstResponder(self)
        if hasMarkedText() { unmarkText() }
        guard page.headings.contains(where: { $0.range == heading.range }) else { return }
        initialPresentation = false
        let selection = NSRange(location: heading.textStart, length: 0)
        note?.moveSelection(selection)
        render(selection: selection, force: true)
        scrollRangeToVisible(selectedRange())
    }

    private var page = MarkdownPage("")
    private var projection = Projection(MarkdownPage(""))
    private var rendering = false
    private var selectionRefresh = false
    private var pendingRange: NSRange?
    private var sourceMode = false
    private var lastWidth: CGFloat = 0
    private var renderedSelection: NSRange?
    private var initialPresentation = true

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func copy(_ sender: Any?) {
        let range = projection.sourceRange(selectedRange())
        guard range.length > 0 else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((page.source as NSString).substring(with: range), forType: .string)
    }

    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        copy(sender)
        insertText("", replacementRange: selectedRange())
    }

    func setup(_ document: NoteDocument) {
        note = document
        document.editor = self
        illustrations.didFinish = { [weak self] job, image in self?.updateIllustration(job, image: image) }
        delegate = self
        allowsUndo = false
        isEditable = true
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        usesFindPanel = true
        drawsBackground = true
        backgroundColor = EditorPalette.paper
        insertionPointColor = .textColor
        textContainerInset = NSSize(width: 56, height: 23)
        textContainer?.lineFragmentPadding = 0
        setAccessibilityLabel("Markdown editor")
        page = MarkdownPage(document.source)
        render(selection: NSRange(location: 0, length: 0), force: true)
    }

    private func updateIllustration(_ job: Illustrations.Drawing, image: NSImage) {
        guard !hasMarkedText(), let storage = textStorage, job.width == Int(max(80, bounds.width - 2 * textContainerInset.width)),
              job.dark == (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua),
              string.utf8.elementsEqual(projection.text.utf8) else { return }
        for marker in projection.markers {
            switch marker.original.kind {
            case let .formula(source, block) where source == job.source && job.kind == (block ? "block" : "inline"): break
            case let .diagram(source) where source == job.source && job.kind == "diagram": break
            default: continue
            }
            guard let attachment = storage.attribute(.attachment, at: marker.display.location, effectiveRange: nil) as? NSTextAttachment
            else { continue }
            attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
            storage.edited(.editedAttributes, range: marker.display, changeInLength: 0)
        }
    }

    override func layout() {
        super.layout()
        let inset = max(min(56, bounds.width * 0.10), (bounds.width - 655) / 2)
        if textContainerInset.width != inset { textContainerInset.width = inset }
        let width = max(80, bounds.width - inset * 2)
        if abs(width - lastWidth) > 1 {
            lastWidth = width
            if note != nil, !rendering, !hasMarkedText() {
                render(selection: projection.sourceRange(selectedRange()), force: true)
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if note != nil, !hasMarkedText() { render(selection: projection.sourceRange(selectedRange()), force: true) }
    }

    func show(_ source: String, selection: NSRange) {
        initialPresentation = false
        page = MarkdownPage(source)
        render(selection: selection, force: true)
        documentChanged?()
    }

    @objc func toggleSource(_ sender: Any?) {
        if hasMarkedText() { unmarkText() }
        let caret = projection.sourceRange(selectedRange())
        sourceMode.toggle()
        render(selection: caret, force: true)
    }

    private func render(selection: NSRange, force: Bool = false) {
        guard !rendering, !hasMarkedText() else { return }
        let context = initialPresentation ? nil : selection
        if !force, context == renderedSelection { return }
        renderedSelection = context
        let next = Projection(page, selection: context, showSource: sourceMode)
        if !force, next.markers == projection.markers { return }
        rendering = true
        defer { rendering = false }
        let clip = enclosingScrollView?.contentView
        let scrollOrigin = clip?.bounds.origin
        projection = next
        let width = max(80, bounds.width - 2 * textContainerInset.width)
        textStorage?.setAttributedString(Typesetting.render(next, width: width, file: note?.fileURL, illustrations: illustrations,
                                                    dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua))
        setSelectedRange(next.displayRange(selection))
        if let clip, let scrollOrigin, clip.bounds.origin != scrollOrigin {
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: scrollOrigin, size: clip.bounds.size)).origin)
        }
        typingAttributes = [.font: Typesetting.body, .foregroundColor: Typesetting.ink]
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !rendering, !hasMarkedText(), string.utf8.elementsEqual(projection.text.utf8) else { return }
        note?.moveSelection(projection.sourceRange(selectedRange()))
        guard !selectionRefresh else { return }
        selectionRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            selectionRefresh = false
            guard !hasMarkedText(), string.utf8.elementsEqual(projection.text.utf8) else { return }
            render(selection: projection.sourceRange(selectedRange()))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !hasMarkedText(), let peers = note?.frame.peers, !peers.isEmpty,
              let manager = layoutManager, let container = textContainer else { return }
        let colors: [NSColor] = [.systemBlue, .systemOrange, .systemPurple, .systemGreen, .systemPink]
        for peer in peers {
            let source = peer.selection.range
            guard NSMaxRange(source) <= page.source.utf16.count else { continue }
            let range = projection.displayRange(source)
            let color = colors[Int(peer.color) % colors.count]
            if range.length > 0 {
                let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                color.withAlphaComponent(0.16).setFill()
                manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                    rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y).fill()
                }
            }
            if let window {
                let head = projection.displayed(Int(peer.selection.end))
                let screen = firstRect(forCharacterRange: NSRange(location: head, length: 0), actualRange: nil)
                var caret = convert(window.convertFromScreen(screen), from: nil)
                caret.size.width = 2
                if caret.height > 0, dirtyRect.intersects(caret) { color.setFill(); caret.fill() }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        initialPresentation = false
        let point = convert(event.locationInWindow, from: nil)
        if !hasMarkedText(), let lm = layoutManager, let container = textContainer, lm.numberOfGlyphs > 0 {
            let location = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = lm.glyphIndex(for: location, in: container)
            if glyph < lm.numberOfGlyphs, lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(location) {
                let index = lm.characterIndexForGlyph(at: glyph)
                if let marker = projection.markers.first(where: { NSLocationInRange(index, $0.display) }) {
                    switch marker.original.kind {
                    case .task(let checked):
                        let selection = projection.sourceRange(selectedRange())
                        let range = NSRange(location: NSMaxRange(marker.original.range) - 2, length: 1)
                        note?.replace(range, with: checked ? " " : "x", selection: selection)
                        return
                    case .table, .image, .rule, .formula, .diagram:
                        let selection = NSRange(location: marker.original.range.location, length: 0)
                        note?.moveSelection(selection)
                        render(selection: selection, force: true)
                        return
                    default: break
                    }
                }
            }
        }
        super.mouseDown(with: event)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        if !hasMarkedText(), string.utf8.elementsEqual(projection.text.utf8) { pendingRange = range }
        return true
    }

    func textDidChange(_ notification: Notification) {
        guard !rendering, !hasMarkedText() else { return }
        commitInput()
    }

    override func unmarkText() {
        super.unmarkText()
        if !rendering { commitInput() }
    }

    private func commitInput() {
        defer { note?.finishComposition() }
        let hint = pendingRange
        pendingRange = nil
        if let edit = projection.edit(after: string, selection: selectedRange(), replacing: hint) {
            note?.replace(edit.range, with: edit.text, selection: edit.selection)
        }
    }

    override func insertNewline(_ sender: Any?) {
        let caret = projection.sourceRange(selectedRange())
        if !sourceMode, !hasMarkedText(), let edit = page.continuingList(at: caret) {
            note?.replace(edit.range, with: edit.text, selection: edit.selection)
        } else {
            super.insertNewline(sender)
        }
    }
}
