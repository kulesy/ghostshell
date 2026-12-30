#if os(macOS)
import XCTest
import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class SidebarPickTests: XCTestCase {
    private func makeState() throws -> SidebarState {
        let name = "SidebarPickTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return SidebarState(defaults: defaults)
    }

    func testTheRowMenusSelectMovesTheAnchorSoAShiftClickRunsFromThatRow() throws {
        let state = try makeState()
        let order = ["a", "b", "c", "d", "e"]
        state.pick = PickRules.anchorAt(.none, "a")
        state.togglePick("c", open: "a")
        XCTAssertEqual(state.selection, ["c"])
        XCTAssertEqual(PickRules.extend(state.pickNow(order), order, "e").ids, ["c", "d", "e"])
    }

    func testLettingGoOfTheLastPickLeavesTheOpenChatSelected() throws {
        let state = try makeState()
        state.togglePick("c", open: "a")
        state.togglePick("c", open: "a")
        XCTAssertFalse(state.picking)
        XCTAssertEqual(state.selection, ["a"])
    }

    func testFoldingAwayAPickedRowTakesItOutOfTheSelection() throws {
        let state = try makeState()
        state.togglePick("a", open: "x")
        state.togglePick("b", open: "x")
        state.prunePick(["a", "c"], open: "x")
        XCTAssertTrue(state.picking)
        XCTAssertEqual(state.selection, ["a"])
        state.prunePick(["c"], open: "x")
        XCTAssertFalse(state.picking)
        XCTAssertEqual(state.selection, ["x"])
    }

    func testClearingTheRingAlsoForgetsWhereAClickLeftTheFocus() throws {
        let state = try makeState()
        state.walkFrom = "session:c"
        state.clearRing()
        XCTAssertNil(state.walkFrom)
    }
}
#endif
