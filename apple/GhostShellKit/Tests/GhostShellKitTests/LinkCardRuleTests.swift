import XCTest
@testable import GhostShellKit

/// When a link's card opens, pins and closes, which public/ui/links.js decides and the Mac badge follows.
final class LinkCardRuleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testAHoverOpensAfterTheOpenWaitAndLeavingBeforeItDoesNot() {
        var rule = LinkCardRule()
        XCTAssertEqual(rule.entered(), .open)
        XCTAssertEqual(rule.left(), nil)
        XCTAssertFalse(rule.isOpen)
        _ = rule.opened()
        XCTAssertEqual(rule.how, .hover)
        XCTAssertNil(rule.entered())
    }

    func testAHoverCardClosesOnLeaveAndStaysWhileThePointerIsOnTheCard() {
        var rule = LinkCardRule()
        _ = rule.opened()
        XCTAssertEqual(rule.left(), .close)
        XCTAssertNil(rule.reachedCard())
        XCTAssertTrue(rule.isOpen)
        XCTAssertEqual(rule.leftCard(), .close)
        _ = rule.closed()
        XCTAssertFalse(rule.isOpen)
    }

    func testAClickedCardStaysWhenThePointerLeaves() {
        var rule = LinkCardRule()
        _ = rule.clicked(at: t0)
        XCTAssertEqual(rule.how, .click)
        XCTAssertNil(rule.left())
        XCTAssertNil(rule.leftCard())
        XCTAssertTrue(rule.isOpen)
    }

    func testAClickOnAHoverCardPinsItAndASecondClickClosesIt() {
        var rule = LinkCardRule()
        _ = rule.opened()
        _ = rule.clicked(at: t0)
        XCTAssertEqual(rule.how, .click)
        XCTAssertNil(rule.left())
        _ = rule.clicked(at: t0.addingTimeInterval(5))
        XCTAssertFalse(rule.isOpen)
    }

    func testTheOpenWaitDoesNotShutOrDemoteACardAClickOpened() {
        var rule = LinkCardRule()
        _ = rule.clicked(at: t0)
        _ = rule.opened()
        XCTAssertEqual(rule.how, .click)
    }

    func testAPressOnTheBadgeThatTheSystemTookForAPressOutsideStillPinsOrCloses() {
        var hover = LinkCardRule()
        _ = hover.opened()
        _ = hover.dismissedBySystem(at: t0)
        _ = hover.clicked(at: t0.addingTimeInterval(0.1))
        XCTAssertEqual(hover.how, .click)

        var pinned = LinkCardRule()
        _ = pinned.clicked(at: t0)
        _ = pinned.dismissedBySystem(at: t0.addingTimeInterval(5))
        _ = pinned.clicked(at: t0.addingTimeInterval(5.1))
        XCTAssertFalse(pinned.isOpen)
    }

    func testAClickLongAfterTheSystemClosedTheCardOpensItAgain() {
        var rule = LinkCardRule()
        _ = rule.clicked(at: t0)
        _ = rule.dismissedBySystem(at: t0.addingTimeInterval(1))
        _ = rule.clicked(at: t0.addingTimeInterval(9))
        XCTAssertEqual(rule.how, .click)
    }

    func testALayoutStampDiffersWhenOnlyABadgeGapChangesWidth() {
        let size = CGSize(width: 300, height: 40)
        let open = LeafLayoutStamp(text: "see it\u{00A0} now", gaps: [58], lines: 1, size: size, origin: .zero)
        var merged = open
        merged.gaps = [66]
        XCTAssertNotEqual(open, merged)
        XCTAssertEqual(open, LeafLayoutStamp(text: "see it\u{00A0} now", gaps: [58], lines: 1, size: size, origin: .zero))
    }
}
