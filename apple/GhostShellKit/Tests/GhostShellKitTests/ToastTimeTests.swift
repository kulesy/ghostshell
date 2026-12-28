import XCTest
@testable import GhostShellKit

final class ToastTimeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testANoteLastsSixSecondsAndTenWithAnAction() {
        XCTAssertEqual(ToastTime(hasAction: false).left, 6)
        XCTAssertEqual(ToastTime(hasAction: true).left, 10)
    }

    func testACopyNoteLastsTheTimeItSets() {
        XCTAssertEqual(ToastTime(hasAction: false, lasts: 2).left, 2)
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

    func testTheFirstMoveOnlyPicksTheAxis() {
        var swipe = ToastSwipe()
        swipe.move(dx: 0.5, dy: 0.5)
        XCTAssertNil(swipe.axis)
        swipe.move(dx: 5, dy: 2)
        XCTAssertEqual(swipe.axis, .x)
        XCTAssertEqual(swipe.amount, 0)
        swipe.move(dx: 30, dy: 90)
        XCTAssertEqual(swipe.amount, 30)
    }

    func testAMoveTheOtherWayGivesWayLessThanTheFinger() {
        var swipe = ToastSwipe()
        swipe.move(dx: 1, dy: 4)
        XCTAssertEqual(swipe.axis, .y)
        swipe.move(dx: 0, dy: -20)
        XCTAssertEqual(swipe.amount, -20 / 2.5, accuracy: 0.0001)
        XCTAssertFalse(swipe.dismisses(after: 0.001))
    }

    func testASwipePastFortyFiveDismissesAndAShortSlowOneDoesNot() {
        var far = ToastSwipe()
        far.move(dx: 2, dy: 0)
        far.move(dx: 45, dy: 0)
        XCTAssertTrue(far.dismisses(after: 5))
        var short = ToastSwipe()
        short.move(dx: 2, dy: 0)
        short.move(dx: 44, dy: 0)
        XCTAssertFalse(short.dismisses(after: 5))
    }

    func testAShortQuickSwipeDismisses() {
        var swipe = ToastSwipe()
        swipe.move(dx: 0, dy: 2)
        swipe.move(dx: 0, dy: 20)
        XCTAssertTrue(swipe.dismisses(after: 0.1))
        XCTAssertFalse(swipe.dismisses(after: 0.2))
    }
}
