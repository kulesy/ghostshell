import XCTest
@testable import GhostShellKit

/// The page's `test/group-drag.test.mjs`, in the same order.
final class GroupDragRulesTests: XCTestCase {
    private let order = ["a", "b", "c", "d"]
    private let area = (left: 0.0, right: 300.0, top: 100.0, bottom: 500.0)
    private let mids = ["a": 120.0, "b": 220.0, "c": 320.0, "d": 420.0]

    private func slot(_ carried: String, _ y: Double, x: Double = 100, order: [String]? = nil, mids: [String: Double]? = nil, area: (left: Double, right: Double, top: Double, bottom: Double)? = nil) -> String? {
        GroupDragRules.slot(order: order ?? self.order, carried: carried, mids: mids ?? self.mids, area: area ?? self.area, at: (x, y)).map { "\($0.side):\($0.beside)" }
    }

    func testAGroupLandsAfterAsManyOthersAsAreAboveThePointer() {
        XCTAssertEqual(slot("a", 330), "before:d")
        XCTAssertEqual(slot("a", 250), "before:c")
        XCTAssertEqual(slot("d", 150), "before:b")
    }

    func testTheVeryTopLandsBeforeTheFirstAndTheVeryBottomAfterTheLast() {
        XCTAssertEqual(slot("c", 101), "before:a")
        XCTAssertEqual(slot("a", 499), "after:d")
        XCTAssertEqual(slot("b", 499), "after:d")
    }

    func testTheCarriedGroupDoesNotCountSoItsOwnHeadingNeverMovesThePlace() {
        XCTAssertNil(slot("b", 200))
        XCTAssertNil(slot("b", 230))
        XCTAssertEqual(slot("b", 110), "before:a")
        XCTAssertEqual(slot("b", 330), "before:d")
    }

    func testAPlaceWhereTheGroupAlreadyIsHasNoTarget() {
        XCTAssertNil(slot("a", 101))
        XCTAssertNil(slot("a", 200))
        XCTAssertNil(slot("d", 499))
        XCTAssertNil(slot("c", 330))
    }

    func testEveryHeightBetweenTwoHeadingsNamesThePlaceBetweenThemSoAnOpenGroupHasNoDeadZone() {
        let tall = ["a": 120.0, "b": 220.0, "c": 700.0, "d": 800.0]
        let wide = (left: 0.0, right: 300.0, top: 100.0, bottom: 1000.0)
        XCTAssertEqual([230.0, 400, 690].map { slot("a", $0, mids: tall, area: wide) }, ["before:c", "before:c", "before:c"])
        XCTAssertEqual(slot("a", 710, mids: tall, area: wide), "before:d")
    }

    func testAPointerOutsideTheGroupsHasNoTarget() {
        XCTAssertNil(slot("c", 99))
        XCTAssertNil(slot("c", 501))
        XCTAssertNil(slot("c", 110, x: -1))
        XCTAssertNil(slot("c", 110, x: 301))
        XCTAssertEqual(slot("c", 110, x: 0), "before:a")
        XCTAssertEqual(slot("c", 110, x: 300), "before:a")
    }

    func testOverTheFixedSectionsAboveOrBelowTheGroupsThereIsNoTarget() {
        let narrow = (left: 0.0, right: 300.0, top: 200.0, bottom: 400.0)
        let near = ["a": 220.0, "b": 280.0, "c": 340.0]
        XCTAssertNil(slot("c", 150, order: ["a", "b", "c"], mids: near, area: narrow))
        XCTAssertNil(slot("a", 450, order: ["a", "b", "c"], mids: near, area: narrow))
        XCTAssertEqual(slot("c", 210, order: ["a", "b", "c"], mids: near, area: narrow), "before:a")
    }

    func testAViewWithNoGroupsOrOnlyTheCarriedOneHasNoPlace() {
        XCTAssertNil(slot("a", 150, order: [], mids: [:]))
        XCTAssertNil(slot("a", 150, order: ["a"], mids: ["a": 120]))
        XCTAssertNil(GroupDragRules.slot(order: order, carried: "a", mids: mids, area: nil, at: (1, 1)))
    }

    func testAHeadingLevelWithThePointerIsBelowItNotAbove() {
        XCTAssertEqual(slot("d", 120), "before:a")
        XCTAssertEqual(slot("d", 121), "before:b")
    }

    func testHomeAndEveryProjectButTheViewAGroupIsInAreWhereItCanMoveTo() {
        let projects = [SessionProject(id: "cp-one", name: "Project One"), SessionProject(id: "cp-two", name: "Project Two")]
        XCTAssertEqual(GroupDragRules.viewTargets(projects, view: nil).map(\.id), ["cp-one", "cp-two"])
        XCTAssertEqual(GroupDragRules.viewTargets(projects, view: nil).map(\.label), ["Project One", "Project Two"])
        XCTAssertEqual(GroupDragRules.viewTargets(projects, view: "cp-one").map(\.id), ["", "cp-two"])
        XCTAssertEqual(GroupDragRules.viewTargets(projects, view: "cp-one").map(\.label), ["Home", "Project Two"])
    }

    func testWithNoProjectsHomeHasNowhereToMoveAGroupAndAProjectThatIsGoneLeavesHome() {
        XCTAssertEqual(GroupDragRules.viewTargets([], view: nil), [])
        XCTAssertEqual(GroupDragRules.viewTargets([SessionProject(id: "cp-one", name: "Project One")], view: "cp-one").map(\.id), [""])
    }

    func testAHeadingIsAHandleWhenItsGroupCanBeOrderedAmongOthersOrMovedToAnotherView() {
        XCTAssertTrue(GroupDragRules.canGrab(edits: true, count: 2, targets: 0))
        XCTAssertTrue(GroupDragRules.canGrab(edits: true, count: 1, targets: 1))
        XCTAssertTrue(GroupDragRules.canGrab(edits: false, count: 3, targets: 1))
        XCTAssertFalse(GroupDragRules.canGrab(edits: true, count: 1, targets: 0))
        XCTAssertFalse(GroupDragRules.canGrab(edits: false, count: 3, targets: 0))
    }

    func testAPointerOverAHeadingNamesTheSlotFromWhichGroupItIsOverAndWhichHalf() {
        let among = ["a", "b", "c", "d"]
        func over(_ carried: String, _ hovered: String, below: Bool) -> String? { GroupDragRules.slot(order: among, carried: carried, over: hovered, below: below).map { "\($0.side):\($0.beside)" } }
        XCTAssertEqual(over("a", "c", below: false), "before:c")
        XCTAssertEqual(over("a", "c", below: true), "before:d")
        XCTAssertEqual(over("a", "d", below: true), "after:d")
        XCTAssertEqual(over("d", "a", below: false), "before:a")
        XCTAssertNil(over("b", "b", below: true))
        XCTAssertNil(over("b", "a", below: true))
        XCTAssertNil(over("a", "x", below: true))
    }
}
