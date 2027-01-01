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

    func testOnlyTheHeadingAGroupWouldLandBesideTakesIt() {
        let organise = OrganiseModel()
        XCTAssertFalse(organise.takesGroup(beside: "g2"))
        organise.over = .slot(DragSlot(side: .after, beside: "g2"))
        XCTAssertTrue(organise.takesGroup(beside: "g2"))
        XCTAssertFalse(organise.takesGroup(beside: "g3"))
        XCTAssertFalse(organise.takesGroup(beside: nil), "A heading with no group, such as Pinned")
        organise.over = .section("g2")
        XCTAssertFalse(organise.takesGroup(beside: "g2"), "A session over the section rings it another way")
    }

    func testARingCoversTheRuleOfItsSectionAndTheNextOne() {
        let organise = OrganiseModel()
        XCTAssertFalse(organise.coversRule(of: "g2", after: "g1"))
        XCTAssertFalse(organise.coversRule(of: "g1", after: nil), "The first section with nothing carried")
        organise.over = .section("g2")
        XCTAssertFalse(organise.coversRule(of: "g1", after: nil))
        XCTAssertTrue(organise.coversRule(of: "g2", after: "g1"))
        XCTAssertTrue(organise.coversRule(of: "g3", after: "g2"))
        XCTAssertFalse(organise.coversRule(of: "g4", after: "g3"))
        organise.over = .slot(DragSlot(side: .after, beside: "g2"))
        XCTAssertTrue(organise.coversRule(of: "g2", after: "g1"))
        XCTAssertFalse(organise.coversRule(of: "g3", after: "g2"), "A carried group rings only the heading")
        organise.over = .nest("a")
        XCTAssertFalse(organise.coversRule(of: "g2", after: "g1"))
    }

    func testAFingersCarriedProjectGoesByTheHalfOfAnotherProjectsRow() {
        let store = UserDefaults(suiteName: "OrganiseDragTests")!
        let app = AppModel(store: MemoryTokenStore(), defaults: store)
        let organise = OrganiseModel()
        defer { organise.endDrag() }
        organise.bind(app, SidebarState(defaults: store))
        _ = app.show(guess: SessionIndex(projects: [SessionProject(id: "p1", name: "Website"), SessionProject(id: "p2", name: "Docs")],
                                         features: SessionFeatures(projectOrder: true)))
        _ = organise.begin(project: "p2")
        XCTAssertEqual(organise.touchOver(rail: "p1", below: false), .slot(DragSlot(side: .before, beside: "p1")))
        XCTAssertEqual(organise.touchOver(rail: "p1", below: true), .slot(DragSlot(side: .after, beside: "p1")))
        XCTAssertNil(organise.touchOver(rail: "p2", below: true), "Not over itself")
        XCTAssertNil(organise.touchOver(rail: nil, below: true), "Home takes no project")
        _ = organise.begin(group: "g1")
        XCTAssertNil(organise.touchOver(rail: "p1", below: true), "A carried group is not ordered among projects")
        _ = organise.begin(project: "p2")
        // As an iPhone's lift leaves it, where the Mac's has met a target already.
        organise.dragMet = false
        XCTAssertNil(organise.fadedProject)
        organise.hover(.slot(DragSlot(side: .before, beside: "p1")), at: "rail:p1")
        XCTAssertEqual(organise.fadedProject, "p2")
        organise.dragHidden = true
        XCTAssertNil(organise.fadedProject, "The fade goes with the hints")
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

/// Orders projects on the scratch server `apple/scripts/test.mjs` starts, and removes them again. It never reaches a real server.
@MainActor
final class OrganiseDragIntegrationTests: XCTestCase {
    func testADroppedProjectIsOrderedOnTheServer() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["GS_SCRATCH_ADDRESS"], let file = env["GS_SCRATCH_PASSWORD_FILE"] else { throw XCTSkip("No scratch server. Run apple/scripts/test.mjs.") }
        let password = try String(contentsOfFile: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let store = UserDefaults(suiteName: "OrganiseDragIntegrationTests")!
        defer { store.removePersistentDomain(forName: "OrganiseDragIntegrationTests") }
        let app = AppModel(store: MemoryTokenStore(), defaults: store)
        try await app.signIn(address: address, password: password)
        defer { app.setVisible(false) }
        let client = try XCTUnwrap(app.client)
        let first = try await client.addProject(name: "Drag order first").id
        let second = try await client.addProject(name: "Drag order second").id
        let organise = OrganiseModel()
        defer { organise.endDrag() }
        organise.bind(app, SidebarState(defaults: store))
        for _ in 0..<100 where app.index?.projects.contains(where: { $0.id == second }) != true {
            await app.refreshIndex()
            try await Task.sleep(for: .milliseconds(100))
        }

        _ = organise.begin(project: second)
        let target = try XCTUnwrap(organise.touchOver(rail: first, below: false), "the scratch server takes a project order")
        organise.take(try XCTUnwrap(organise.carried), over: target)

        var order: [String] = []
        for _ in 0..<100 where order != [second, first] {
            try await Task.sleep(for: .milliseconds(100))
            order = try await client.sessionIndex().projects.map(\.id).filter { $0 == first || $0 == second }
        }
        XCTAssertEqual(order, [second, first])
        try await client.removeProject(first)
        try await client.removeProject(second)
    }
}
