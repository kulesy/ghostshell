import XCTest
@testable import GhostShellScreens

final class PageIconTests: XCTestCase {
    private func ends(_ d: String) -> [CGPoint] {
        SVGPath.segments(d).compactMap {
            switch $0 {
            case .move(let p), .line(let p), .curve(let p, _, _): p
            case .close: nil
            }
        }
    }

    func testNumbersRunTogetherAndTakeASignOrAPoint() {
        // `1.69.9` is 1.69 then .9, and `-.586` is a negative fraction.
        XCTAssertEqual(SVGPath.segments("M2.586 17.414l1.69.9-.586.5"), [
            .move(CGPoint(x: 2.586, y: 17.414)), .line(CGPoint(x: 2.586 + 1.69, y: 17.414 + 0.9)), .line(CGPoint(x: 2.586 + 1.69 - 0.586, y: 17.414 + 0.9 + 0.5)),
        ])
    }

    func testRelativeCommandsStartFromTheCurrentPoint() {
        let points = ends("M2 9V5h3.9v2m9 16 3-3-3-3")
        let expected = [CGPoint(x: 2, y: 9), CGPoint(x: 2, y: 5), CGPoint(x: 5.9, y: 5), CGPoint(x: 5.9, y: 7), CGPoint(x: 14.9, y: 23), CGPoint(x: 17.9, y: 20), CGPoint(x: 14.9, y: 17)]
        XCTAssertEqual(points.count, expected.count)
        for (got, want) in zip(points, expected) {
            XCTAssertEqual(got.x, want.x, accuracy: 1e-9)
            XCTAssertEqual(got.y, want.y, accuracy: 1e-9)
        }
    }

    func testAnArcBecomesCurvesThatEndOnItsEndpoint() {
        // A half circle from (0,0) to (10,0) is two quarter turns, and bulges the way the sweep flag says.
        let pieces = SVGPath.segments("M0 0a5 5 0 0 1 10 0")
        XCTAssertEqual(pieces.count, 3)
        guard case .curve(let mid, _, _) = pieces[1], case .curve(let end, _, _) = pieces[2] else { return XCTFail("The arc is curves: \(pieces)") }
        XCTAssertEqual(mid.x, 5, accuracy: 1e-6)
        XCTAssertEqual(mid.y, -5, accuracy: 1e-6)
        XCTAssertEqual(end.x, 10, accuracy: 1e-9)
        XCTAssertEqual(end.y, 0, accuracy: 1e-9)
    }

    func testEveryPageIconParsesWithoutLosingItsEnd() {
        for icon in [PageIconShape.messageSquarePlus, .trash, .terminal, .play, .square, .copy, .rotateCcw, .folderPlus, .folder, .folderInput, .pencil, .archive, .x, .circleUser, .keyRound, .indentIncrease, .pin, .search, .panelLeft, .inbox, .file, .download, .code, .page, .newTab, .laptop, .externalLink, .circlePlay, .pause, .calendarClock, .calendarPlus, .arrowUp] {
            XCTAssertFalse(icon.path.isEmpty)
            for d in icon.paths { XCTAssertFalse(SVGPath.segments(d).isEmpty, d) }
        }
        // `M16.5 7.5h.01` is the key's dot: a move then a line.
        XCTAssertEqual(ends("M16.5 7.5h.01"), [CGPoint(x: 16.5, y: 7.5), CGPoint(x: 16.51, y: 7.5)])
    }
}
