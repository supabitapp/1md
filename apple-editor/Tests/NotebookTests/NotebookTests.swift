import AppKit
import XCTest
@testable import OneMDMac

@MainActor
final class NotebookTests: XCTestCase {
    private func waitFor(file: StaticString = #filePath, line: UInt = #line, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !ready() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for notebook changes", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func testNativeEditorPairsMergesAndKeepsItsCaretAndLocalUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let host = try NoteDocument(directory: root.appendingPathComponent("host"))
        let peerDirectory = root.appendingPathComponent("peer")
        var peer: NoteDocument? = try NoteDocument(directory: peerDirectory)
        let window = DocumentWindow(note: host)
        let editor = window.editor
        let seed = "Coast 🌊"
        editor.insertText(seed, replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(host.source, seed)
        host.invite()
        try await waitFor { host.invitation != nil }
        peer?.join(try XCTUnwrap(host.invitation).url)
        try await waitFor { peer?.source == seed && host.invitation == nil }
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        peer?.replace(NSRange(location: 0, length: 0), with: "Go ", selection: NSRange(location: 3, length: 0))
        try await waitFor { host.source == "Go " + seed }
        XCTAssertEqual(editor.selectedRange().location, 5)
        let end = NSRange(location: host.source.utf16.count, length: 0)
        editor.setSelectedRange(end)
        editor.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: end)
        peer?.replace(NSRange(location: 0, length: 0), with: "北 ", selection: NSRange(location: 2, length: 0))
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(host.source, "Go " + seed)
        editor.insertText("日本", replacementRange: editor.markedRange())
        let merged = "北 Go " + seed + "日本"
        try await waitFor { host.source == merged && peer?.source == merged }
        host.history(redo: false)
        XCTAssertEqual(host.source, "北 Go " + seed)
        try await waitFor { peer?.source == "北 Go " + seed && host.source == peer?.source }
        peer = nil
        editor.insertText("!", replacementRange: NSRange(location: host.source.utf16.count, length: 0))
        peer = try NoteDocument(directory: peerDirectory)
        try await waitFor { peer?.source == "北 Go " + seed + "!" }
        let first = host.frame.note
        host.listNotes("")
        let second = try XCTUnwrap(peer?.notebook.importMarkdown(text: "# Travel"))
        try await waitFor { host.notes.contains { $0.id == second.note && $0.title == "Travel" } }
        XCTAssertEqual(host.frame.note, first)
        _ = peer?.notebook.setDeleted(note: second.note, deleted: true)
        try await waitFor { !host.notes.contains { $0.id == second.note } }
        _ = peer?.notebook.setDeleted(note: second.note, deleted: false)
        try await waitFor { host.notes.contains { $0.id == second.note } }
        host.select(second.note)
        XCTAssertEqual(host.source, "# Travel")
        withExtendedLifetime(window) {}
    }

    func testImportedMarkdownStaysInTheLibraryWhenReopened() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = root.appendingPathComponent("notebook")
        var model: NoteDocument? = try NoteDocument(directory: dir, defaults: defaults)
        let file = root.appendingPathComponent("Original.md")
        try "# Original".write(to: file, atomically: true, encoding: .utf8)
        try model?.importFile(file)
        let id = try XCTUnwrap(model?.frame.note)
        model?.replace(NSRange(location: 2, length: 8), with: "Updated", selection: NSRange(location: 9, length: 0))
        model = nil
        model = try NoteDocument(directory: dir, defaults: defaults)
        try model?.importFile(file)
        XCTAssertEqual(model?.frame.note, id)
        XCTAssertEqual(model?.source, "# Updated")
        XCTAssertEqual(model?.notebook.notes(deleted: false, query: "").count, 1)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# Original")
    }
}
