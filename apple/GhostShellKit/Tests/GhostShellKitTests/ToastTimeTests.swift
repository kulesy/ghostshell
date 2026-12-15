import XCTest
@testable import GhostShellKit

final class ToastTimeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testANoteLastsSixSecondsAndTenWithAnAction() {
        XCTAssertEqual(ToastTime(hasAction: false).left, 6)
        XCTAssertEqual(ToastTime(hasAction: true).left, 10)
    }

    func testHoldingKeepsWhatIsLeft() {
        var time = ToastTime(hasAction: true)
        time.set(held: false, at: start)
        time.set(held: true, at: start.addingTimeInterval(4))
        XCTAssertEqual(time.left, 6)
        time.set(held: false, at: start.addingTimeInterval(100))
        time.set(held: true, at: start.addingTimeInterval(101))
        XCTAssertEqual(time.left, 5)
    }

    func testSettingTheSameStateTwiceChangesNothing() {
        var time = ToastTime(hasAction: false)
        time.set(held: true, at: start)
        XCTAssertEqual(time.left, 6)
        time.set(held: false, at: start)
        time.set(held: false, at: start.addingTimeInterval(3))
        time.set(held: true, at: start.addingTimeInterval(4))
        XCTAssertEqual(time.left, 2)
    }

    func testTimeNeverGoesBelowZero() {
        var time = ToastTime(hasAction: false)
        time.set(held: false, at: start)
        time.set(held: true, at: start.addingTimeInterval(60))
        XCTAssertEqual(time.left, 0)
    }
}
