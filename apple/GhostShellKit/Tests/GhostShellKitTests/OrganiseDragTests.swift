import GhostShellKit
import XCTest
@testable import GhostShellScreens

@MainActor
final class OrganiseDragTests: XCTestCase {
    private func heading(_ id: String) throws -> SidebarHeading {
        let group = try JSONDecoder().decode(SessionGroup.self, from: Data(#"{"id":"\#(id)","name":"Release","sessions":[]}"#.utf8))
        return SidebarHeading(id: id, title: group.name, kind: .group, group: group)
    }

    func testAFingersCarriedGroupGoesByTheHalfOfAnotherGroupsHeading() throws {
        let organise = OrganiseModel()
        defer { organise.endDrag() }
        _ = organise.begin(group: "g1")
        XCTAssertEqual(organise.touchOver(on: try heading("g2"), below: false), .slot(DragSlot(side: .before, beside: "g2")))
        XCTAssertEqual(organise.touchOver(on: try heading("g2"), below: true), .slot(DragSlot(side: .after, beside: "g2")))
        XCTAssertNil(organise.touchOver(on: try heading("g1"), below: true))
        XCTAssertNil(organise.touchOver(on: SidebarHeading(id: "pinned", title: "Pinned", kind: .pinned), below: true))
    }

    func testHiddenHintsComeBackOverATarget() {
        let organise = OrganiseModel()
        defer { organise.endDrag() }
        _ = organise.begin(sessions: ["a"])
        XCTAssertEqual(organise.shownCarrying, ["a"], "The Mac shows a drag's hints from its start")
        organise.dragHidden = true
        XCTAssertEqual(organise.shownCarrying, [])
        XCTAssertEqual(organise.fadedRows, [], "The fade goes with the hints")
        XCTAssertEqual(organise.liftedRows, ["a"], "The drop rules still know what is carried")
        organise.hover(.section("pinned"), at: "heading:pinned")
        XCTAssertEqual(organise.shownCarrying, ["a"])
        XCTAssertEqual(organise.fadedRows, ["a"])
        organise.endDrag()
        XCTAssertEqual(organise.fadedRows, [])
    }

    func testACarriedGroupDimsOnceItsDragHasMetATarget() {
        let store = UserDefaults(suiteName: "OrganiseDragTests")!
        let app = AppModel(store: MemoryTokenStore(), defaults: store)
        let organise = OrganiseModel()
        defer { organise.endDrag() }
        organise.bind(app, SidebarState(defaults: store))
        _ = app.show(guess: SessionIndex(groups: [SessionGroup(id: "g1", name: "Release", sessions: [SessionRow(id: "head", children: [SessionRow(id: "kid")])]),
                                                  SessionGroup(id: "g2", name: "Support", sessions: [SessionRow(id: "other")])]))
        _ = organise.begin(group: "g1")
        // As an iPhone's lift leaves it, where the Mac's has met a target already.
        organise.dragMet = false
        organise.hover(nil, at: "row:head")
        XCTAssertNil(organise.fadedGroup, "A long press that only opens the menu dims nothing")
        XCTAssertFalse(organise.faded("head"))
        organise.hover(.slot(DragSlot(side: .after, beside: "g2")), at: "heading:g2")
        XCTAssertEqual(organise.fadedGroup, "g1")
        XCTAssertTrue(organise.faded("head"))
        XCTAssertTrue(organise.faded("kid"))
        XCTAssertFalse(organise.faded("other"))
        organise.dragHidden = true
        XCTAssertNil(organise.fadedGroup, "The fade goes with the hints")
        XCTAssertFalse(organise.faded("head"))
        organise.dragHidden = false
        organise.endDrag()
        XCTAssertNil(organise.fadedGroup)
        XCTAssertFalse(organise.faded("head"))
    }
}
