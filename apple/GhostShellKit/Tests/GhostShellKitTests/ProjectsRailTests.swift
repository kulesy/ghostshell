import GhostShellKit
import SwiftUI
import XCTest
@testable import GhostShellScreens

@MainActor
final class ProjectsRailTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "ProjectsRailTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    /// With no server the save is refused, so a note says the name was sent and no note says it was dropped.
    private func typed(_ text: String) -> OrganiseModel {
        let organise = OrganiseModel()
        organise.newProject()
        organise.draft = text
        return organise
    }

    private func settled(_ organise: OrganiseModel) async throws {
        for _ in 0..<100 where organise.saving { try await Task.sleep(for: .milliseconds(10)) }
    }

    #if os(macOS)
    func testAClickThatClosesTheRailSavesTheNameTypedInIt() async throws {
        let organise = typed("Archive")
        let store = defaults()
        let app = AppModel(store: MemoryTokenStore(), defaults: store)
        organise.bind(app, SidebarState(defaults: store))
        organise.saveRailName()
        organise.cancelName()
        XCTAssertTrue(organise.saving)
        try await settled(organise)
        XCTAssertEqual(app.toasts.note?.problem, true, "a refusal after the field has gone shows as a note")
        XCTAssertNil(organise.namingProblem)
    }

    func testClosingTheRailWithoutAClickDropsTheName() {
        let organise = typed("Archive")
        organise.cancelName()
        organise.saveRailName()
        XCTAssertFalse(organise.saving)
    }

    func testAnEmptyNameIsNotSent() {
        let organise = typed("  ")
        organise.saveRailName()
        XCTAssertFalse(organise.saving)
        XCTAssertNil(organise.naming)
    }

    func testTheRailDocksFromTheWidthTheMediaQueryUses() {
        XCTAssertFalse(ProjectsRail.isWide(895))
        XCTAssertTrue(ProjectsRail.isWide(896))
    }

    func testTheDockedStateIsKeptAndTheSheetIsNot() {
        let store = defaults()
        let rail = ProjectsRail(defaults: store)
        XCTAssertFalse(rail.open, "the docked rail starts shut")
        rail.toggle()
        XCTAssertTrue(rail.open)
        XCTAssertTrue(ProjectsRail(defaults: store).docked, "the open state is kept")

        rail.fit(width: 640)
        XCTAssertFalse(rail.open, "the sheet starts shut whatever the docked state is")
        rail.toggle()
        XCTAssertTrue(rail.open)
        rail.fit(width: 960)
        XCTAssertTrue(rail.docked)
    }

    func testGrowingWideShutsTheSheet() {
        let rail = ProjectsRail(defaults: defaults())
        rail.fit(width: 640)
        rail.reveal()
        XCTAssertTrue(rail.open)
        rail.fit(width: 960)
        XCTAssertFalse(rail.open, "the sheet does not carry over to the docked rail")
    }

    func testAPickClosesTheSheetButNotTheDock() {
        let rail = ProjectsRail(defaults: defaults())
        rail.fit(width: 640)
        rail.reveal()
        rail.closeSheet()
        XCTAssertFalse(rail.open)
        rail.fit(width: 960)
        rail.reveal()
        rail.closeSheet()
        XCTAssertTrue(rail.open)
    }

    func testTheSheetIsEighteenRemHeldToTheWindow() {
        XCTAssertEqual(ProjectsRail.sheetWidth(window: 800, rem: 15), 270)
        XCTAssertEqual(ProjectsRail.sheetWidth(window: 200, rem: 15), 200)
        XCTAssertEqual(ProjectsRail.dockWidth(rem: 15), 210)
    }

    func testOnlyAWaitingChatLightsTheDotAndOnlyWhileTheRailIsShut() {
        XCTAssertEqual(ProjectsRail.dot(.waiting, open: false), .waiting)
        XCTAssertNil(ProjectsRail.dot(.waiting, open: true))
        XCTAssertNil(ProjectsRail.dot(.working, open: false))
        XCTAssertNil(ProjectsRail.dot(nil, open: false))
    }
    #endif

    func testArrowsWalkTheStopsWithoutWrapping() {
        XCTAssertEqual(ProjectsRail.stop(.down, focused: 1, current: 0, count: 4), 2)
        XCTAssertEqual(ProjectsRail.stop(.up, focused: 1, current: 0, count: 4), 0)
        XCTAssertNil(ProjectsRail.stop(.up, focused: 0, current: 0, count: 4))
        XCTAssertNil(ProjectsRail.stop(.down, focused: 3, current: 0, count: 4))
        XCTAssertEqual(ProjectsRail.stop(.first, focused: 2, current: 0, count: 4), 0)
        XCTAssertEqual(ProjectsRail.stop(.last, focused: 2, current: 0, count: 4), 3)
    }

    func testTheWalkStartsOnTheCurrentViewAndHandlesNoStops() {
        XCTAssertEqual(ProjectsRail.stop(.down, focused: nil, current: 2, count: 4), 2)
        XCTAssertNil(ProjectsRail.stop(.first, focused: nil, current: 2, count: 4))
        XCTAssertNil(ProjectsRail.stop(.down, focused: nil, current: 0, count: 0))
    }
}
