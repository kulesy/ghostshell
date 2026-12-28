import XCTest
@testable import GhostShellKit

final class NewSessionRulesTests: XCTestCase {
    // Home has a group, project p1 has two groups, one family is nested in the project's second group, and Pinned and Started here each hold a session.
    private func sample() throws -> SessionIndex {
        let json = """
        {
          "projects": [{"id": "p1", "name": "Alpha"}],
          "pinned": [{"id": "pin", "title": "Pinned", "cwd": "/w/pin", "pinned": true, "group": "gp"}],
          "groups": [
            {"id": "gh", "name": "Home group", "project": null, "sessions": [{"id": "h1", "title": "Home one", "cwd": "/w/h", "group": "gh"}]},
            {"id": "gp", "name": "First", "project": "p1", "sessions": [{"id": "nocwd", "title": "No folder", "group": "gp"}]},
            {"id": "gq", "name": "Second", "project": "p1", "sessions": [
              {"id": "fam", "title": "Family", "cwd": "/w/q", "group": "gq", "children": [{"id": "kid", "title": "Kid", "cwd": "/w/kid", "group": "gq", "parent": "fam"}]}]},
            {"id": "gx", "name": "Lost", "project": "deleted", "sessions": [{"id": "lost", "title": "Lost one", "cwd": "/w/x", "group": "gx"}]}
          ],
          "started": [{"id": "st", "title": "Started", "cwd": "/w/st"}]
        }
        """
        return try JSONDecoder().decode(SessionIndex.self, from: Data(json.utf8))
    }

    func testBesideGivesTheFolderAndTheGroupOnlyWhenTheGroupIsInAProject() throws {
        let ix = try sample()
        XCTAssertEqual(NewSessionRules.beside(ix, "fam"), NewSessionRules.Beside(cwd: "/w/q", group: "gq"))
        XCTAssertEqual(NewSessionRules.beside(ix, "kid"), NewSessionRules.Beside(cwd: "/w/kid", group: "gq"), "a nested session takes its family's group")
        XCTAssertEqual(NewSessionRules.beside(ix, "h1"), NewSessionRules.Beside(cwd: "/w/h", group: nil), "a Home group gives its folder alone")
        XCTAssertEqual(NewSessionRules.beside(ix, "lost"), NewSessionRules.Beside(cwd: "/w/x", group: nil), "a group in a project the list no longer has shows in Home")
        XCTAssertEqual(NewSessionRules.beside(ix, "pin"), NewSessionRules.Beside(cwd: "/w/pin", group: nil), "a pinned session gives its folder alone")
        XCTAssertEqual(NewSessionRules.beside(ix, "st"), NewSessionRules.Beside(cwd: "/w/st", group: nil))
        XCTAssertNil(NewSessionRules.beside(ix, "nocwd"), "a session with no folder has nothing to start beside")
        XCTAssertNil(NewSessionRules.beside(ix, "missing"))
    }

    func testASessionInAProjectGroupStartsBesideItInAnyView() throws {
        let ix = try sample()
        for view in [nil, "p1"] as [String?] {
            XCTAssertEqual(NewSessionRules.start(ix, page: .session("fam"), view: view), NewSessionStart(beside: "fam"))
            XCTAssertEqual(NewSessionRules.start(ix, page: .session("kid"), view: view), NewSessionStart(beside: "kid"))
        }
    }

    func testOtherSessionsStartInTheOpenProjectsFirstGroupElseBesideThemElseHome() throws {
        let ix = try sample()
        XCTAssertEqual(NewSessionRules.start(ix, page: .session("h1"), view: "p1"), NewSessionStart(group: "gp"))
        XCTAssertEqual(NewSessionRules.start(ix, page: .session("h1"), view: nil), NewSessionStart(beside: "h1"), "Home has no first group, so it starts in the session's folder")
        XCTAssertEqual(NewSessionRules.start(ix, page: .session("pin"), view: nil), NewSessionStart(beside: "pin"))
        XCTAssertEqual(NewSessionRules.start(ix, page: .session("nocwd"), view: nil), NewSessionStart(), "no folder, no first group")
        XCTAssertEqual(NewSessionRules.start(ix, page: .session("missing"), view: nil), NewSessionStart())
    }

    func testAGroupsChatInAProjectStartsInThatGroup() throws {
        let ix = try sample()
        XCTAssertEqual(NewSessionRules.start(ix, page: .group("gq"), view: nil), NewSessionStart(group: "gq"))
        XCTAssertEqual(NewSessionRules.start(ix, page: .group("gq"), view: "p1"), NewSessionStart(group: "gq"), "not the project's first group")
        XCTAssertEqual(NewSessionRules.start(ix, page: .group("gh"), view: "p1"), NewSessionStart(group: "gp"), "a Home group's chat gives way to the open project's first group")
        XCTAssertEqual(NewSessionRules.start(ix, page: .group("gh"), view: nil), NewSessionStart(), "Home")
        XCTAssertEqual(NewSessionRules.start(ix, page: .group("started"), view: nil), NewSessionStart(), "a built-in section is no group")
    }

    func testAnyOtherPageStartsInTheOpenProjectsFirstGroupOrHome() throws {
        let ix = try sample()
        XCTAssertEqual(NewSessionRules.start(ix, page: .other, view: "p1"), NewSessionStart(group: "gp"))
        XCTAssertEqual(NewSessionRules.start(ix, page: .other, view: nil), NewSessionStart())
        XCTAssertEqual(NewSessionRules.start(ix, page: .other, view: "deleted"), NewSessionStart(), "a project the list no longer has shows Home")
    }

    func testTheNewSessionPageStaysWhenItIsPlacedInAProjectOrUnderAParent() throws {
        let ix = try sample()
        for view in [nil, "p1"] as [String?] {
            for here in [NewSessionStart(parent: "fam"), NewSessionStart(group: "gq"), NewSessionStart(beside: "fam")] {
                XCTAssertEqual(NewSessionRules.start(ix, page: .newSession(here), view: view), here)
            }
        }
        XCTAssertEqual(NewSessionRules.start(ix, page: .newSession(NewSessionStart(parent: "h1")), view: "p1"), NewSessionStart(parent: "h1"), "a parent is never moved")
    }

    func testTheNewSessionPageMovesToTheOpenProjectsFirstGroupWhenItIsNotPlaced() throws {
        let ix = try sample()
        for here in [NewSessionStart(), NewSessionStart(group: "gh"), NewSessionStart(beside: "h1"), NewSessionStart(beside: "nocwd")] {
            XCTAssertEqual(NewSessionRules.start(ix, page: .newSession(here), view: "p1"), NewSessionStart(group: "gp"))
            XCTAssertEqual(NewSessionRules.start(ix, page: .newSession(here), view: nil), here, "Home has no first group, so the page stays")
        }
    }
}
