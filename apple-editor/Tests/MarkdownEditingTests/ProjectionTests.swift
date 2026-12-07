import XCTest
@testable import MarkdownEditing

final class ProjectionTests: XCTestCase {
    func testRichMarkersKeepExactMarkdownCoordinates() {
        let source = "🌊\r\n# **North**\r\n- [ ] Pack\r\n  - [x] Nested\r\n\r\n```\n- [ ] literal\n```"
        let view = Projection(MarkdownPage(source))
        XCTAssertTrue(view.text.contains("North"))
        XCTAssertFalse(view.text.contains("**"))
        XCTAssertTrue(view.text.contains("- [ ] literal"))
        let tasks = view.markers.filter { if case .task = $0.original.kind { true } else { false } }
        XCTAssertEqual(tasks.map { (source as NSString).substring(with: view.sourceRange($0.display)) }, ["- [ ]", "- [x]"])
        let pack = (source as NSString).range(of: "Pack")
        XCTAssertEqual(view.sourceRange(view.displayRange(pack)), pack)
        XCTAssertEqual(view.sourceRange(NSRange(location: 0, length: view.text.utf16.count)).length, source.utf16.count)
    }

    func testInlineFormattingTableAndSourceMode() {
        let source = "**bold** *fine* ~~old~~ ==light== [word](target) `code`\n\n| A | B |\n|---|---|\n| 🌊 | 2 |"
        let page = MarkdownPage(source)
        let normal = Projection(page)
        XCTAssertTrue(normal.text.hasPrefix("bold fine old light word code"), normal.text)
        XCTAssertTrue(normal.markers.contains { if case .table = $0.original.kind { true } else { false } })
        XCTAssertEqual(Projection(page, showSource: true).text, source)
        XCTAssertTrue(Projection(page, selection: NSRange(location: 3, length: 0)).text.hasPrefix("**bold** fine"))
    }
}

extension ProjectionTests {
    func testMarkupInsideTableCellsAndInlineHTML() throws {
        let source = #"""
        A <u>quiet</u> cove &amp; beach, \*literal\*.

        | Place | Guide |
        | --- | --- |
        | **Cove** | `tide` |
        """#
        let view = Projection(MarkdownPage(source))
        XCTAssertTrue(view.text.hasPrefix("A quiet cove & beach, *literal*."), view.text)
        let cells = try XCTUnwrap(view.markers.compactMap { marker -> [[TableCell]]? in
            if case let .table(rows, _) = marker.original.kind { return rows }
            return nil
        }.first)
        XCTAssertEqual(cells[1].map(\.text), ["Cove", "tide"])
        XCTAssertEqual(cells[1][0].styles.map(\.style), [.strong])
        XCTAssertEqual(cells[1][1].styles.map(\.style), [.code])
    }
}
