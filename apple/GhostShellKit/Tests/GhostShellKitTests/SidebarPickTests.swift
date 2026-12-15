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

    func testClearingTheRingAlsoForgetsWhereAClickLeftTheFocus() throws {
        let state = try makeState()
        state.walkFrom = "session:c"
        state.clearRing()
        XCTAssertNil(state.walkFrom)
    }
}
#endif
