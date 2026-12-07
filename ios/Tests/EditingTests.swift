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

    func testHeadingResizesWithoutMovingSelection() throws {
        let view = NoteTextView()
        view.configureTypography()
        view.text = "# Tide pools 🌊\nField notes"
        let range = (view.text as NSString).range(of: "🌊")
        view.selectedRange = range
        func headingSize() throws -> CGFloat {
            let font = try XCTUnwrap(view.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
            return font.pointSize
        }
        view.traitOverrides.preferredContentSizeCategory = .large
        view.updateTraitsIfNeeded()
        let size = try headingSize()
        view.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        view.updateTraitsIfNeeded()
        XCTAssertGreaterThan(try headingSize(), size)
        XCTAssertEqual(view.selectedRange, range)
        XCTAssertEqual(view.text, "# Tide pools 🌊\nField notes")
    }

    func testPickerShowsTheMatchingBodyLine() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = try Notebook.open(directory: directory.path, listener: SilentListener())
        _ = notebook.edit(text: "#\n# Tide pools\nMeet at the north steps.\nBring binoculars.", selection: Selection(start: 0, end: 0))
        let result = try XCTUnwrap(notebook.notes(deleted: false, query: "").first)
        XCTAssertEqual(result.title, "Tide pools")
        XCTAssertEqual(result.preview, "Meet at the north steps.")
        XCTAssertEqual(notebook.notes(deleted: false, query: "BINOCULARS").first?.preview, "Bring binoculars.")
    }

    func testMarkdownMarkersRevealOnTheSelectedLineAndPreserveSource() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = NotebookModel(directory: directory)
        let notebook = try XCTUnwrap(model.notebook)
        let view = NoteTextView()
        view.configureTypography()
        view.model = model
        model.editor = view
        let source = "# Coast 🌊\n\n- [ ] Bring **water**"
        model.show(notebook.edit(text: source, selection: Selection(start: 0, end: 0)))
        let layout = view.layoutManager
        func hidden(_ offset: Int) -> Bool {
            layout.propertyForGlyph(at: layout.glyphIndexForCharacter(at: offset)).contains(.null)
        }
        XCTAssertTrue(hidden(0))
        let bracket = (source as NSString).range(of: "[").location
        XCTAssertTrue(hidden(bracket))
        let dash = (source as NSString).range(of: "- [ ]").location
        let glyph = layout.glyphIndexForCharacter(at: dash)
        XCTAssertNotEqual(layout.glyph(at: glyph), 0)
        XCTAssertGreaterThan(layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: view.textContainer).width, 5)
        let window = try XCTUnwrap((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow)
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: bracket, length: 0)
        view.updateRevealedLines()
        XCTAssertFalse(hidden(bracket))
        XCTAssertTrue(hidden(0))
        XCTAssertEqual(view.text, source)
        XCTAssertEqual(view.selectedRange.location, bracket)
    }

    func testShowingAnInvitationLeavesTheClipboardAlone() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = NotebookModel(directory: directory)
        let clipboardRevision = UIPasteboard.general.changeCount
        model.requestInvitation()
        try await waitFor { model.invitationURL != nil }
        let url = try XCTUnwrap(model.invitationURL)
        model.requestInvitation()
        XCTAssertEqual(model.invitationURL, url)
        XCTAssertEqual(UIPasteboard.general.changeCount, clipboardRevision)
    }

    func testScannerRejectsUnrelatedAndMalformedCodes() async throws {
        for payload in ["https://example.com", "onemd://pair/1md-invalid", "onemd://other/1md-invalid"] {
            XCTAssertFalse(isPairingInvitation(value: payload))
            let image = try XCTUnwrap(InvitationQR.image(payload))
            let png = try XCTUnwrap(UIImage(cgImage: image).pngData())
            let decoded = await InvitationQR.readImage(png)
            XCTAssertNil(decoded)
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
        let issued = try XCTUnwrap(peer?.activeInvitation())
        XCTAssertEqual(issued.code, invite)
        XCTAssertTrue(isPairingInvitation(value: issued.code))
        XCTAssertLessThanOrEqual(issued.remainingMs, 300_000)
        let image = try XCTUnwrap(InvitationQR.image(issued.url))
        let photo = try XCTUnwrap(UIImage(cgImage: image).pngData())
        let decoded = await InvitationQR.readImage(photo)
        XCTAssertEqual(decoded, issued.url)
        _ = phone.join(invitation: try XCTUnwrap(decoded))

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

        XCTAssertNil(peer?.activeInvitation())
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

        view.selectedRange = (view.text as NSString).range(of: "coast")
        model.apply(.bold)
        let formatted = (merged + "!").replacingOccurrences(of: "coast", with: "**coast**")
        try await waitFor { peer?.refresh().text == formatted && view.text == formatted }
        XCTAssertEqual(view.selectedRange, (formatted as NSString).range(of: "coast"))
        try await waitFor {
            let font = view.textStorage.attribute(.font, at: view.selectedRange.location, effectiveRange: nil) as? UIFont
            return font?.fontDescriptor.symbolicTraits.contains(.traitBold) == true
        }
        model.apply(.bold)
        try await waitFor { peer?.refresh().text == merged + "!" && view.text == merged + "!" }
    }
}
