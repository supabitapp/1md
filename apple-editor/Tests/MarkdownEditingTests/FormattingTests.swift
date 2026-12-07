import XCTest
@testable import MarkdownEditing

final class FormattingTests: XCTestCase {
    func testFormatAndRemoveProjectedSelectionWithEmoji() throws {
        let source = "🌊 tide"
        let selection = NSRange(location: 0, length: source.utf16.count)
        let bold = try XCTUnwrap(MarkdownCommand.bold.edit(in: source, selection: selection))
        XCTAssertEqual(bold.text, "**🌊 tide**")
        XCTAssertEqual((bold.text as NSString).substring(with: bold.selection), source)
        let view = Projection(MarkdownPage(bold.text))
        let full = view.sourceRange(NSRange(location: 0, length: view.text.utf16.count))
        let undoStyle = try XCTUnwrap(MarkdownCommand.bold.edit(in: bold.text, selection: full))
        XCTAssertEqual(undoStyle.text, source)
        XCTAssertEqual(undoStyle.selection, selection)
    }

    func testMultilineListPreservesCRLFAndFollowingParagraph() throws {
        let source = "one\r\n  two\r\nthree"
        let range = NSRange(location: 0, length: 10)
        let list = try XCTUnwrap(MarkdownCommand.numbered.edit(in: source, selection: range))
        let result = (source as NSString).replacingCharacters(in: list.range, with: list.text)
        XCTAssertEqual(result, "1. one\r\n  2. two\r\nthree")
        let removed = try XCTUnwrap(MarkdownCommand.numbered.edit(in: result, selection: list.selection))
        XCTAssertEqual((result as NSString).replacingCharacters(in: removed.range, with: removed.text), source)
    }

    func testLinkSelectsDestinationAndOutlineSkipsFencedHeading() throws {
        let link = try XCTUnwrap(MarkdownCommand.link.edit(in: "map", selection: NSRange(location: 0, length: 3)))
        XCTAssertEqual(link.text, "[map](https://)")
        XCTAssertEqual((link.text as NSString).substring(with: link.selection), "https://")
        let source = "# **Coast**\n\n```\n# Example\n```\n\nBay 🌊\n-----"
        let headings = MarkdownPage(source).headings
        XCTAssertEqual(headings.map(\.title), ["Coast", "Bay 🌊"])
        XCTAssertEqual(headings.map(\.level), [1, 2])
        XCTAssertEqual(headings.first?.textStart, 2)
        XCTAssertEqual(headings.last?.textStart, (source as NSString).range(of: "Bay").location)
        XCTAssertTrue((source as NSString).substring(with: try XCTUnwrap(headings.last).range).hasPrefix("Bay 🌊"))
    }

    func testDividerOnANewLinePreservesPrecedingParagraph() throws {
        let source = "Coast\r\nTide"
        let edit = try XCTUnwrap(MarkdownCommand.divider.edit(in: source, selection: (source as NSString).range(of: "Tide")))
        let result = (source as NSString).replacingCharacters(in: edit.range, with: edit.text)
        XCTAssertEqual(result, "Coast\r\n\r\n---\r\n")
        XCTAssertTrue(MarkdownPage(result).headings.isEmpty)
    }
}
