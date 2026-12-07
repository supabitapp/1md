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
    private(set) var frame: EditorFrame?
    private(set) var failure: String?
    private(set) var invitationCopiedAt: Date?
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
        if editor?.markedTextRange != nil {
            waitingForComposition = true
            return
        }
        waitingForComposition = false
        if let editor { commit(editor) }
        show(notebook.refresh())
        if let code = notebook.takeInvitation() {
            UIPasteboard.general.setItems([["public.utf8-plain-text": code]],
                options: [.expirationDate: Date().addingTimeInterval(300)])
            invitationCopiedAt = Date()
        }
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

    func copyInvitation() {
        invitationCopiedAt = nil
        notebook?.invite()
        receive()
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
