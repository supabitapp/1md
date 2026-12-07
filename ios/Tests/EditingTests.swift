import UIKit
import XCTest
@testable import OneMD

private final class SilentListener: NotebookListener {
    func changed() {}
}

@MainActor
final class EditingTests: XCTestCase {
    private func waitFor(_ predicate: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(20)
        while !predicate() {
            guard clock.now < deadline else { throw NSError(domain: "Pairing timed out", code: 1) }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    func testConcurrentEmojiEditsSelectionCompositionAndReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = NotebookModel(directory: root.appendingPathComponent("phone"))
        let phone = try XCTUnwrap(model.notebook)
        let peerDir = root.appendingPathComponent("peer").path
        var peer: Notebook? = try Notebook.open(directory: peerDir, listener: SilentListener())
        let seed = "🌊 coast"
        _ = peer?.edit(text: seed, selection: Selection(start: 2, end: 2))
        peer?.invite()
        var invite: String?
        try await waitFor {
            _ = peer?.refresh()
            invite = peer?.takeInvitation()
            return invite != nil
        }
        _ = phone.join(invitation: try XCTUnwrap(invite))

        let view = NoteTextView()
        let coordinator = NoteEditor.Coordinator()
        defer { withExtendedLifetime(coordinator) {} }
        view.model = model
        model.editor = view
        view.delegate = coordinator
        let window = try XCTUnwrap((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow)
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        view.becomeFirstResponder()
        try await waitFor { _ = peer?.refresh(); return view.text == seed }

        view.selectedRange = NSRange(location: 3, length: 5)
        model.moved(view)
        _ = peer?.edit(text: "Go " + seed, selection: Selection(start: 3, end: 3))
        try await waitFor { _ = peer?.refresh(); return view.text == "Go " + seed }
        XCTAssertEqual(view.selectedRange, NSRange(location: 6, length: 5))

        view.selectedRange = NSRange(location: 5, length: 0)
        model.moved(view)
        view.insertText("A")
        model.typed(view)
        _ = peer?.edit(text: "Go 🌊B coast", selection: Selection(start: 6, end: 6))
        try await waitFor {
            let other = peer?.refresh()
            return ["Go 🌊AB coast", "Go 🌊BA coast"].contains(view.text)
                && other?.text == view.text && model.frame?.peers.first != nil
        }
        let afterA = NSMaxRange((view.text as NSString).range(of: "A"))
        XCTAssertEqual(view.selectedRange, NSRange(location: afterA, length: 0))

        let baseline = view.text!
        view.selectedRange = NSRange(location: (baseline as NSString).length, length: 0)
        view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        _ = peer?.edit(text: "北 " + baseline, selection: Selection(start: 2, end: 2))
        try await Task.sleep(for: .milliseconds(250))
        model.receive()
        XCTAssertNotNil(view.markedTextRange)
        XCTAssertTrue(view.text.hasSuffix("にほん"))
        XCTAssertEqual(model.frame?.text, baseline)
        view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
        view.unmarkText()
        model.typed(view)
        let merged = "北 " + baseline + "日本"
        try await waitFor { peer?.refresh().text == merged && view.text == merged }
        XCTAssertEqual(view.selectedRange, NSRange(location: merged.utf16.count, length: 0))

        peer = nil
        view.insertText("!")
        model.typed(view)
        peer = try Notebook.open(directory: peerDir, listener: SilentListener())
        try await waitFor { peer?.refresh().text == merged + "!" }
    }
}
