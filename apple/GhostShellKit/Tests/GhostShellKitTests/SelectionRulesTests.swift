import CoreGraphics
import XCTest
@testable import GhostShellKit

final class SelectionRulesTests: XCTestCase {
    func testTwoParagraphsArePartedByABlankLine() {
        let text = SelectionRules.text([.init("end of one", before: 2, after: 2), .init("start of two", before: 2, after: 2)])
        XCTAssertEqual(text, "end of one\n\nstart of two")
    }

    func testAHeadingAndAParagraphTakeTheLargerGap() {
        XCTAssertEqual(SelectionRules.text([.init("Title"), .init("body", before: 2, after: 2)]), "Title\n\nbody")
        XCTAssertEqual(SelectionRules.text([.init("one"), .init("two")]), "one\ntwo")
    }

    func testTableCellsOfARowAreJoinedByATab() {
        let text = SelectionRules.text([.init("a"), .init("b", sameRow: true), .init("c"), .init("d", sameRow: true)])
        XCTAssertEqual(text, "a\tb\nc\td")
    }

    func testAnEmptyPieceAddsNoBreak() {
        XCTAssertEqual(SelectionRules.text([.init("a"), .init(""), .init("b")]), "a\nb")
    }

    func testSlicingCountsCharactersAndSkipsPadding() {
        XCTAssertEqual(SelectionRules.slice("a😀bc", from: 1, to: 3), "😀b")
        XCTAssertEqual(SelectionRules.slice("\u{00A0}code\u{00A0} x", from: 0, to: 8, skipping: [0..<1, 5..<6]), "code x")
        XCTAssertEqual(SelectionRules.slice("abc", from: -4, to: 99), "abc")
    }

    func testUTF16OffsetsMapToCharacters() {
        XCTAssertEqual(SelectionRules.characterOffsets(of: "a😀b"), [0, 1, 1, 2, 3])
        XCTAssertEqual(SelectionRules.characterOffsets(of: "e\u{0301}x"), [0, 0, 1, 2])
    }

    func testADoubleClickPicksAWordASpaceOrAMark() {
        XCTAssertEqual(SelectionRules.word(in: "say hello, you", at: 6), 4..<9)
        XCTAssertEqual(SelectionRules.word(in: "say hello, you", at: 3), 3..<4)
        XCTAssertEqual(SelectionRules.word(in: "say hello, you", at: 9), 9..<10)
        XCTAssertEqual(SelectionRules.word(in: "say hello, you", at: 14), 11..<14)
        XCTAssertEqual(SelectionRules.word(in: "", at: 0), 0..<0)
    }

    func testADoubleClickPicksTheCharacterUnderThePointer() {
        // "hello, you": "o" spans 40...50, so its right half is past the gap the nearest-edge rule rounds to.
        let edges: [CGFloat] = [0, 10, 20, 30, 40, 50, 55, 60, 70, 80, 90]
        XCTAssertEqual(SelectionRules.characterIndex(edges: edges, at: 47), 4)
        XCTAssertEqual(SelectionRules.characterIndex(edges: edges, at: 40), 4)
        XCTAssertEqual(SelectionRules.characterIndex(edges: edges, at: 52), 5)
        XCTAssertEqual(SelectionRules.word(in: "hello, you", at: 4), 0..<5)
    }

    func testAPointerBesideALinePicksItsFirstOrLastCharacter() {
        let edges: [CGFloat] = [10, 20, 30]
        XCTAssertEqual(SelectionRules.characterIndex(edges: edges, at: 2), 0)
        XCTAssertEqual(SelectionRules.characterIndex(edges: edges, at: 99), 1)
        XCTAssertNil(SelectionRules.characterIndex(edges: [5], at: 5))
        XCTAssertNil(SelectionRules.characterIndex(edges: [], at: 5))
    }

    func testAScrollBoxCutsABlockDownToWhatItShows() {
        let output = CGRect(x: 0, y: 100, width: 300, height: 600)
        let box = CGRect(x: 0, y: 100, width: 300, height: 220)
        XCTAssertEqual(SelectionRules.visiblePart(of: output, clippedBy: box), box)
        XCTAssertEqual(SelectionRules.visiblePart(of: output, clippedBy: .infinite), output)
        XCTAssertNil(SelectionRules.visiblePart(of: output, clippedBy: CGRect(x: 0, y: 900, width: 300, height: 50)))
    }

    func testTextBelowALongToolOutputIsNotTakenForTheOutput() {
        let output = CGRect(x: 0, y: 100, width: 300, height: 600)
        let paragraph = CGRect(x: 0, y: 340, width: 300, height: 40)
        let shown = SelectionRules.visiblePart(of: output, clippedBy: CGRect(x: 0, y: 100, width: 300, height: 220))!
        let point = CGPoint(x: 50, y: 350)
        XCTAssertEqual(SelectionRules.nearest([output, paragraph], to: point), 0)
        XCTAssertEqual(SelectionRules.nearest([shown, paragraph], to: point), 1)
    }

    func testNearestSkipsBlocksWithNothingShowing() {
        XCTAssertNil(SelectionRules.nearest([], to: .zero))
        XCTAssertNil(SelectionRules.nearest([.null], to: .zero))
        XCTAssertEqual(SelectionRules.nearest([.null, CGRect(x: 0, y: 50, width: 10, height: 10)], to: .zero), 1)
        XCTAssertEqual(SelectionRules.nearest([CGRect(x: 0, y: 50, width: 10, height: 10), CGRect(x: 0, y: 20, width: 10, height: 10)], to: .zero), 1)
    }

    func testBlocksReadByMessageThenTopThenLeft() {
        let a = CGRect(x: 0, y: 10, width: 5, height: 5)
        XCTAssertTrue(SelectionRules.reads(1, CGRect(x: 0, y: 900, width: 5, height: 5), before: 2, a))
        XCTAssertTrue(SelectionRules.reads(2, a, before: 2, CGRect(x: 0, y: 11, width: 5, height: 5)))
        XCTAssertTrue(SelectionRules.reads(2, a, before: 2, CGRect(x: 4, y: 10, width: 5, height: 5)))
        XCTAssertFalse(SelectionRules.reads(2, a, before: 2, a))
    }
}

final class QuoteButtonPlacementTests: XCTestCase {
    private let view = CGRect(x: 100, y: 50, width: 600, height: 400)
    private let size = CGSize(width: 80, height: 32)
    private func lines(firstLeft: CGFloat = 140, firstTop: CGFloat = 200, lastRight: CGFloat = 320, lastBottom: CGFloat = 260) -> (CGRect, CGRect) {
        (CGRect(x: firstLeft, y: firstTop, width: 1, height: 1), CGRect(x: lastRight, y: lastBottom, width: 0, height: 0))
    }
    private func place(_ pair: (CGRect, CGRect), in box: CGRect? = nil) -> CGPoint {
        QuoteRules.placeButton(first: pair.0, last: pair.1, view: box ?? view, size: size)
    }

    func testTheButtonGoesBelowTheLastLineAtItsEnd() {
        XCTAssertEqual(place(lines()), CGPoint(x: 320, y: 266))
    }

    func testTheButtonGoesAboveTheFirstLineWhenThereIsNoRoomBelow() {
        XCTAssertEqual(place(lines(firstTop: 380, lastBottom: 440)), CGPoint(x: 140, y: 342))
    }

    func testTheRoomBelowLeavesOutTheFadeStrip() {
        XCTAssertEqual(place(lines(firstTop: 330, lastBottom: 372)).y, 378)
        XCTAssertEqual(place(lines(firstTop: 330, lastBottom: 373)).y, 292)
    }

    func testTheButtonStaysInsideTheThreadAtEitherSide() {
        XCTAssertEqual(place(lines(lastRight: 690)).x, 614)
        XCTAssertEqual(place(lines(firstLeft: 90, firstTop: 380, lastBottom: 440)).x, 106)
    }

    func testTheButtonStaysInsideWhenTheSelectionRunsOutOfSight() {
        XCTAssertEqual(place(lines(firstTop: -500, lastBottom: -440)).y, 56)
        XCTAssertEqual(place(lines(firstTop: 900, lastBottom: 960)).y, 378)
    }

    func testAShortThreadStillGetsAButtonAtItsTop() {
        let short = CGRect(x: 0, y: 0, width: 300, height: 50)
        XCTAssertEqual(place(lines(firstLeft: 10, firstTop: 10, lastRight: 100, lastBottom: 30), in: short), CGPoint(x: 10, y: 6))
    }
}
