import XCTest
@testable import GhostShellScreens

final class WordmarkTests: XCTestCase {
    func testTheDrawingFillsItsBoxAndNoMore() {
        let box = CGRect(x: 0, y: 0, width: 3440, height: 1742)
        let bounds = Wordmark().path(in: box).boundingRect
        XCTAssertTrue(box.insetBy(dx: -1, dy: -1).contains(bounds), "\(bounds)")
        // Both lines are drawn: the second sits in the lower half, and the first in the upper.
        XCTAssertLessThan(bounds.minY, 100)
        XCTAssertGreaterThan(bounds.maxY, 1600)
        XCTAssertGreaterThan(bounds.width, 3300)
    }

    func testItScalesToItsRect() {
        let bounds = Wordmark().path(in: CGRect(x: 10, y: 20, width: 344, height: 174.2)).boundingRect
        XCTAssertTrue(CGRect(x: 9, y: 19, width: 346, height: 176.2).contains(bounds), "\(bounds)")
    }
}
