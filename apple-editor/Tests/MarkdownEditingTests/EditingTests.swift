import XCTest
@testable import MarkdownEditing

final class EditingTests: XCTestCase {
    func testEditingRepeatedTextRespectsCaretAndUnicode() throws {
        let source = "# 🌝\n\n**echo** echo"
        let view = Projection(MarkdownPage(source))
        let range = (view.text as NSString).range(of: "🌝")
        let updated = (view.text as NSString).replacingCharacters(in: range, with: "🌚")
        let caret = NSRange(location: NSMaxRange(range), length: 0)
        let edit = try XCTUnwrap(view.edit(after: updated, selection: caret, replacing: range))
        XCTAssertEqual((source as NSString).replacingCharacters(in: edit.range, with: edit.text), "# 🌚\n\n**echo** echo")
        let tail = (view.text as NSString).range(of: "echo", options: .backwards)
        let deletion = try XCTUnwrap(view.edit(after: (view.text as NSString).replacingCharacters(in: tail, with: ""),
                                               selection: NSRange(location: tail.location, length: 0), replacing: tail))
        XCTAssertEqual((source as NSString).replacingCharacters(in: deletion.range, with: deletion.text), "# 🌝\n\n**echo** ")
    }

    func testContinueCheckedTaskOrderedListAndEmptyItem() throws {
        for (line, expected) in [("- [x] Send draft", "\n- [ ] "), ("9. Tides", "\n10. "), ("- ", "")] {
            let edit = try XCTUnwrap(MarkdownPage(line).continuingList(at: NSRange(location: line.utf16.count, length: 0)))
            XCTAssertEqual(edit.text, expected)
            if expected.isEmpty { XCTAssertEqual(edit.range, NSRange(location: 0, length: 2)) }
        }
        XCTAssertNil(MarkdownPage("```\n- a\n```").continuingList(at: NSRange(location: 7, length: 0)))
    }

    func testMathematicsDiagramUnderlineAndLiteralCode() {
        let source = "~under~ $a_b$ `$literal$` $(x)$\n\n$$\nx+y\n$$\n\n```mermaid\nflowchart LR\n A-->B\n```"
        let view = Projection(MarkdownPage(source))
        XCTAssertEqual(view.markers.compactMap { if case let .formula(value, _) = $0.original.kind { value } else { nil } },
                       ["a_b", "x", "\nx+y\n"])
        XCTAssertTrue(view.markers.contains { if case .diagram = $0.original.kind { true } else { false } })
        XCTAssertTrue(view.page.styles.contains { $0.style == .underline })
        XCTAssertTrue(view.text.contains("$literal$"))
        XCTAssertEqual(Projection(view.page, showSource: true).text, source)
    }
}
