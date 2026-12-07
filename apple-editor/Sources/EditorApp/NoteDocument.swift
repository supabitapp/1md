import AppKit
import os

@objc(NoteDocument)
final class NoteDocument: NSDocument {
    private nonisolated let contents = OSAllocatedUnfairLock(initialState: "")
    var source: String { contents.withLock { $0 } }
    private let storage = NSTextStorage()
    private weak var editor: WritingView?

    override class var autosavesInPlace: Bool { true }
    override func data(ofType typeName: String) throws -> Data { Data(source.utf8) }
    override func read(from data: Data, ofType typeName: String) throws {
        guard let value = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        contents.withLock { $0 = value }
        Task { @MainActor in
            if source == value { editor?.reloadIfNeeded(value) }
        }
    }

    func replace(_ range: NSRange, with value: String, selection: NSRange, previous: NSRange) {
        let original = source as NSString
        let removed = original.substring(with: range)
        let inverse = NSRange(location: range.location, length: value.utf16.count)
        undoManager?.registerUndo(withTarget: self) { document in
            document.replace(inverse, with: removed, selection: previous, previous: selection)
        }
        let updated = original.replacingCharacters(in: range, with: value)
        contents.withLock { $0 = updated }
        editor?.show(source, selection: selection)
    }

    override func makeWindowControllers() {
        let size = NSSize(width: 740, height: 680)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let container = NSTextContainer(size: NSSize(width: size.width, height: CGFloat.greatestFiniteMagnitude))
        let layout = EditorLayout()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = WritingView(frame: scroll.bounds, textContainer: container)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        window.contentView = scroll
        editor = view
        view.setup(self)
        window.center()
        addWindowController(NSWindowController(window: window))
        window.makeFirstResponder(view)
    }
}
