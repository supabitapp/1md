import AppKit
import Observation

private final class NotebookWake: NotebookListener {
    @MainActor weak var document: NoteDocument?

    func changed() {
        Task { @MainActor [weak self] in self?.document?.receive() }
    }
}

@MainActor @Observable
final class NoteDocument {
    let notebook: Notebook
    private(set) var frame: EditorFrame
    private(set) var invitation: PairingInvitation?
    private(set) var notes: [NoteEntry]
    var source: String { frame.text }
    var fileURL: URL? {
        imports[frame.note].map { URL(fileURLWithPath: $0) }
    }

    @ObservationIgnored weak var editor: WritingView?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let importsKey: String
    @ObservationIgnored private var imports: [String: String]
    @ObservationIgnored private var deferred = false
    @ObservationIgnored private var listQuery: String?

    static func open() throws -> NoteDocument {
        let dir: URL
        if let path = ProcessInfo.processInfo.environment["ONEMD_DATA_DIR"] {
            dir = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true).appendingPathComponent("1md")
        }
        return try NoteDocument(directory: dir)
    }

    init(directory: URL, defaults: UserDefaults = .standard) throws {
        self.defaults = defaults
        importsKey = "Imported files " + directory.standardizedFileURL.path
        imports = defaults.dictionary(forKey: importsKey) as? [String: String] ?? [:]
        let listener = NotebookWake()
        notebook = try Notebook.open(directory: directory.path, listener: listener)
        frame = notebook.refresh()
        notes = []
        listener.document = self
    }

    func receive() {
        guard editor?.hasMarkedText() != true else { deferred = true; return }
        deferred = false
        show(notebook.refresh())
        let active = notebook.activeInvitation()
        if active?.code != invitation?.code { invitation = active }
    }

    func finishComposition() {
        if deferred { receive() }
    }

    func invite() {
        notebook.invite()
        receive()
    }

    func join(_ code: String) {
        show(notebook.join(invitation: code))
    }

    func listNotes(_ query: String?) {
        listQuery = query
        if let query { notes = notebook.notes(deleted: false, query: query) }
    }

    func select(_ id: String) {
        finishInput()
        guard id != frame.note else { return }
        show(notebook.select(note: id))
    }

    func create() {
        finishInput()
        show(notebook.create())
    }

    func importFile(_ url: URL) throws {
        finishInput()
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        if let id = imports.first(where: { $0.value == path })?.key, notebook.notes(deleted: false, query: "").contains(where: { $0.id == id }) {
            select(id)
            return
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        let imported = notebook.importMarkdown(text: text)
        imports = imports.filter { $0.value != path }
        imports[imported.note] = path
        defaults.set(imports, forKey: importsKey)
        show(imported)
    }

    func finishInput() {
        if editor?.hasMarkedText() == true { editor?.unmarkText() }
        finishComposition()
    }

    func moveSelection(_ range: NSRange) {
        notebook.moveSelection(selection: Selection(range))
    }

    func replace(_ range: NSRange, with value: String, selection: NSRange) {
        let text = (source as NSString).replacingCharacters(in: range, with: value)
        show(notebook.edit(text: text, selection: Selection(selection)))
    }

    func history(redo: Bool) {
        finishInput()
        show(notebook.history(redo: redo))
    }

    private func show(_ next: EditorFrame) {
        let changed = next.note != frame.note || !next.text.utf8.elementsEqual(frame.text.utf8)
        let peersChanged = frame.peers != next.peers
        frame = next
        if changed { editor?.show(next.text, selection: next.selection.range) }
        if peersChanged || changed { editor?.needsDisplay = true }
        if let listQuery { notes = notebook.notes(deleted: false, query: listQuery) }
    }
}

extension Selection {
    init(_ range: NSRange) {
        self.init(start: UInt32(clamping: range.location), end: UInt32(clamping: NSMaxRange(range)))
    }

    var range: NSRange {
        NSRange(location: Int(min(start, end)), length: Int(max(start, end) - min(start, end)))
    }
}
