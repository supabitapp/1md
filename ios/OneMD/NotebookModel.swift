import MarkdownEditing
import Observation
import UIKit

private final class NetworkListener: NotebookListener {
    @MainActor weak var model: NotebookModel?

    func changed() {
        Task { @MainActor [weak self] in self?.model?.receive() }
    }
}

@Observable @MainActor
final class NotebookModel {
    private(set) var notebook: Notebook?
    var isEditing = false
    private(set) var frame: EditorFrame?
    private(set) var failure: String?
    private(set) var invitationCopiedAt: Date?
    private(set) var invitationURL: String?
    @ObservationIgnored private var copyWhenReady = false
    @ObservationIgnored weak var editor: NoteTextView?
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var waitingForComposition = false

    init(directory: URL? = nil) {
        do {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
            let listener = NetworkListener()
            listener.model = self
            notebook = try Notebook.open(directory: (directory ?? root.appendingPathComponent("Notebook")).path, listener: listener)
            receive()
        } catch {
            failure = String(describing: error)
        }
    }

    func receive() {
        guard let notebook else { return }
        updateInvitation(notebook.activeInvitation())
        if editor?.markedTextRange != nil {
            waitingForComposition = true
            return
        }
        waitingForComposition = false
        if let editor { commit(editor) }
        show(notebook.refresh())
    }

    func typed(_ view: NoteTextView) {
        guard !applying, view.markedTextRange == nil else { return }
        commit(view)
        if waitingForComposition { receive() }
    }

    func moved(_ view: NoteTextView) {
        guard !applying, view.markedTextRange == nil, let text = frame?.text,
              view.text.utf8.elementsEqual(text.utf8) else { return }
        notebook?.moveSelection(selection: view.selection)
    }

    private func commit(_ view: NoteTextView) {
        guard let notebook, let frame, !view.text.utf8.elementsEqual(frame.text.utf8) else { return }
        show(notebook.edit(text: view.text, selection: view.selection))
    }

    func apply(_ command: MarkdownCommand) {
        guard let editor, let notebook else { return }
        finishInput()
        guard let frame, let edit = command.edit(in: frame.text, selection: editor.selectedRange) else { return }
        let text = (frame.text as NSString).replacingCharacters(in: edit.range, with: edit.text)
        let selection = Selection(start: UInt32(clamping: edit.selection.location), end: UInt32(clamping: NSMaxRange(edit.selection)))
        show(notebook.edit(text: text, selection: selection))
        editor.becomeFirstResponder()
        editor.scrollRangeToVisible(editor.selectedRange)
    }

    func jump(to heading: DocumentHeading) {
        guard let editor, let frame,
              MarkdownPage(frame.text).headings.contains(where: { $0.range == heading.range && $0.title == heading.title }) else { return }
        editor.selectedRange = NSRange(location: heading.textStart, length: 0)
        moved(editor)
        editor.scrollRangeToVisible(heading.range)
    }

    func requestInvitation(copy: Bool = false) {
        guard let notebook else { return }
        copyWhenReady = copy
        if let active = notebook.activeInvitation() {
            updateInvitation(active)
        } else {
            notebook.invite()
            receive()
        }
    }

    private func updateInvitation(_ active: PairingInvitation?) {
        if invitationURL != active?.url { invitationURL = active?.url }
        guard copyWhenReady, let active else { return }
        copyWhenReady = false
        UIPasteboard.general.setItems([["public.utf8-plain-text": active.code]],
            options: [.expirationDate: Date().addingTimeInterval(Double(active.remainingMs) / 1000)])
        invitationCopiedAt = Date()
    }

    func finishInput() {
        guard let editor else { return }
        if editor.markedTextRange != nil { editor.unmarkText() }
        typed(editor)
    }

    func show(_ next: EditorFrame) {
        let previous = frame
        applying = true
        frame = next
        editor?.display(next, previous: previous)
        applying = false
    }
}
