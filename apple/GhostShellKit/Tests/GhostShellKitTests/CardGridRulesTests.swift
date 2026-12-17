import XCTest
@testable import GhostShellKit

final class CardGridRulesTests: XCTestCase {
    func testColumnsFollowAutoFill() {
        // 18 rem is 270pt at the Mac's 15pt rem, with a 0.75rem gap of 11.25pt.
        XCTAssertEqual(CardGridRules.columns(width: 270, minimum: 270, gap: 11.25), 1)
        XCTAssertEqual(CardGridRules.columns(width: 551.25, minimum: 270, gap: 11.25), 2)
        XCTAssertEqual(CardGridRules.columns(width: 551, minimum: 270, gap: 11.25), 1)
        XCTAssertEqual(CardGridRules.columns(width: 900, minimum: 270, gap: 11.25), 3)
    }

    func testNarrowWidthIsOneColumn() {
        XCTAssertEqual(CardGridRules.columns(width: 200, minimum: 270, gap: 11.25), 1)
        XCTAssertEqual(CardGridRules.columns(width: 0, minimum: 270, gap: 11.25), 1)
    }

    func testColumnWidthSharesTheGaps() {
        XCTAssertEqual(CardGridRules.columnWidth(width: 551.25, columns: 2, gap: 11.25), 270)
        XCTAssertEqual(CardGridRules.columnWidth(width: 300, columns: 1, gap: 11.25), 300)
    }

    func testCardsFlowInSourceOrder() {
        let cells = CardGridRules.cells(full: [false, false, false], columns: 2)
        XCTAssertEqual(cells.map(\.row), [0, 0, 1])
        XCTAssertEqual(cells.map(\.column), [0, 1, 0])
    }

    func testAFullRowCardLeavesAGapAndKeepsOrder() {
        let cells = CardGridRules.cells(full: [false, true, false, false], columns: 2)
        XCTAssertEqual(cells, [Cell(row: 0, column: 0, span: 1), Cell(row: 1, column: 0, span: 2), Cell(row: 2, column: 0, span: 1), Cell(row: 2, column: 1, span: 1)])
    }

    func testAFullRowFirstOrOnOneColumn() {
        XCTAssertEqual(CardGridRules.cells(full: [true, false], columns: 3), [Cell(row: 0, column: 0, span: 3), Cell(row: 1, column: 0, span: 1)])
        XCTAssertEqual(CardGridRules.cells(full: [false, true, false], columns: 1).map(\.row), [0, 1, 2])
    }
}

private typealias Cell = CardGridRules.Cell
