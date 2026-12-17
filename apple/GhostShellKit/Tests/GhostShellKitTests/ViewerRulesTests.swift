import CoreGraphics
import XCTest
@testable import GhostShellScreens

final class ViewerRulesTests: XCTestCase {
    func testKeysPanByTheStepsOfThePage() throws {
        let stage = CGSize(width: 1000, height: 600)
        XCTAssertEqual(ViewerRules.pan(.right, stage: stage), CGSize(width: -100, height: 0))
        XCTAssertEqual(ViewerRules.pan(.left, stage: stage), CGSize(width: 100, height: 0))
        XCTAssertEqual(ViewerRules.pan(.down, stage: stage), CGSize(width: 0, height: -60))
        XCTAssertEqual(ViewerRules.pan(.up, stage: stage), CGSize(width: 0, height: 60))
        XCTAssertEqual(try XCTUnwrap(ViewerRules.pan(.pageDown, stage: stage)).height, -540, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(ViewerRules.pan(.pageUp, stage: stage)).height, 540, accuracy: 0.001)
        XCTAssertLessThan(try XCTUnwrap(ViewerRules.pan(.end, stage: stage)).height, -stage.height)
        XCTAssertGreaterThan(try XCTUnwrap(ViewerRules.pan(.home, stage: stage)).height, stage.height)
        XCTAssertNil(ViewerRules.pan(.escape, stage: stage))
        XCTAssertNil(ViewerRules.pan(.tab, stage: stage))
    }

    func testTabWrapsAroundTheControls() {
        XCTAssertEqual(ViewerRules.tabTarget(count: 3, at: -1, back: false), 0)
        XCTAssertEqual(ViewerRules.tabTarget(count: 3, at: -1, back: true), 2)
        XCTAssertEqual(ViewerRules.tabTarget(count: 3, at: 2, back: false), 0)
        XCTAssertEqual(ViewerRules.tabTarget(count: 3, at: 0, back: true), 2)
        XCTAssertEqual(ViewerRules.tabTarget(count: 3, at: 1, back: false), 2)
        XCTAssertEqual(ViewerRules.tabTarget(count: 0, at: -1, back: false), -1)
    }

    func testFocusGoesToTheNearestThumbnail() {
        let keys = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(ViewerRules.nearestThumb(shown: ["a", "c", "e"], keys: keys, start: 2, opened: "c"), 1)
        XCTAssertEqual(ViewerRules.nearestThumb(shown: ["a", "c", "e"], keys: keys, start: 2, opened: "x"), 1)
        XCTAssertEqual(ViewerRules.nearestThumb(shown: ["a", "e"], keys: keys, start: 3, opened: "d"), 1)
        XCTAssertEqual(ViewerRules.nearestThumb(shown: ["a", "e"], keys: keys, start: 1, opened: "b"), 0)
        XCTAssertNil(ViewerRules.nearestThumb(shown: ["x"], keys: keys, start: 1, opened: "b"))
        XCTAssertNil(ViewerRules.nearestThumb(shown: [], keys: keys, start: 1, opened: "b"))
    }

    func testAClickClosesOnlyWhenItBeganOnTheBackdropAndStayedPut() {
        XCTAssertTrue(ViewerRules.closesOnClick(startedOnBackdrop: true, travelled: 0))
        XCTAssertTrue(ViewerRules.closesOnClick(startedOnBackdrop: true, travelled: 6))
        XCTAssertFalse(ViewerRules.closesOnClick(startedOnBackdrop: true, travelled: 7))
        XCTAssertFalse(ViewerRules.closesOnClick(startedOnBackdrop: false, travelled: 0))
    }

    func testWheelZoomAndSettle() {
        XCTAssertEqual(ViewerRules.wheelZoom(0), 1, accuracy: 0.0001)
        XCTAssertEqual(ViewerRules.wheelZoom(-100), ViewerRules.wheelZoom(-50), accuracy: 0.0001)
        XCTAssertGreaterThan(ViewerRules.wheelZoom(-10), 1)
        XCTAssertLessThan(ViewerRules.wheelZoom(10), 1)
        XCTAssertEqual(ViewerRules.settled(1.03, fit: 1), 1)
        XCTAssertEqual(ViewerRules.settled(1.2, fit: 1), 1.2)
        XCTAssertEqual(ViewerRules.settled(0.5, fit: 0.5), 0.5)
    }

    func testFilesComeBeforePictures() {
        XCTAssertEqual(ViewerRules.slots(files: 2, pictures: 2), [.file(0), .file(1), .picture(0), .picture(1)])
        XCTAssertEqual(ViewerRules.slots(files: 0, pictures: 1), [.picture(0)])
    }

    /// Widths measured from the page at a 15px root: a 210 card, a 112.5 tile and a 7.5 gap in a 524 column.
    func testAttachmentsWrapAsThePagesThumbsDo() {
        func box(cards: [CGFloat], tiles: Int) -> (width: CGFloat, rows: [[Int]]) {
            ViewerRules.thumbs(natural: cards + Array(repeating: 112.5, count: tiles), gap: 7.5, limit: 524) { $0 < cards.count ? min(210, $1) : 112.5 }
        }
        XCTAssertEqual(box(cards: [170.9], tiles: 1).width, 290.9, accuracy: 0.01)
        XCTAssertEqual(box(cards: [170.9], tiles: 1).rows, [[0], [1]])
        XCTAssertEqual(box(cards: [127.5], tiles: 2).rows, [[0, 1], [2]])
        XCTAssertEqual(box(cards: [112, 112], tiles: 0).rows, [[0], [1]])
        XCTAssertEqual(box(cards: [363.4], tiles: 1).rows, [[0, 1]])
        XCTAssertEqual(box(cards: [112], tiles: 0).width, 112)
        XCTAssertEqual(box(cards: [], tiles: 5).rows, [[0, 1, 2, 3], [4]])
    }
}
