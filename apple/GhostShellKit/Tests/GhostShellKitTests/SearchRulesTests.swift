import XCTest
@testable import GhostShellKit

final class SearchRulesTests: XCTestCase {
    private func index(_ json: String) throws -> SessionIndex { try JSONDecoder().decode(SessionIndex.self, from: Data(json.utf8)) }

    // Home has a group, project Alpha has another, and one routine has two runs. The times run a to z so the newest is "z".
    private let sample = """
    {
      "projects": [{"id": "p1", "name": "Alpha"}],
      "groups": [
        {"id": "g-home", "name": "Docs", "project": null, "sessions": [
          {"id": "a", "title": "Plan the release", "lastActivityAt": 1000, "cwd": "/w/web", "branch": "main"},
          {"id": "b", "title": "Write notes", "lastActivityAt": 2000, "children": [{"id": "kid", "title": "Check release", "parent": "b", "lastActivityAt": 3000}]}]},
        {"id": "g-p1", "name": "Release train", "project": "p1", "session": {"id": "chat", "state": "working"}, "sessions": [{"id": "z", "title": "Ship it", "lastActivityAt": 4000, "state": "waiting"}]}
      ],
      "routines": [{"name": "nightly", "title": "Nightly", "latest": {"id": "n1", "title": "x", "routine": "nightly", "lastActivityAt": 500}, "earlier": [{"id": "n0", "routine": "nightly"}]}],
      "started": [], "ungrouped": [], "other": [], "pinned": []
    }
    """

    private func ids(_ sections: [SearchSection]) -> [[String]] { sections.map { $0.items.map(\.id) } }

    func testAllWithNoWordsShowsRecentsProjectsAndActions() throws {
        let sections = SearchRules.sections(.all, index: try index(sample), archived: [], query: "")
        XCTAssertEqual(sections.map(\.title), ["Recents", "Projects", "Actions"])
        XCTAssertEqual(sections[0].items.map(\.id), ["z", "kid", "b", "a", "n1", "n0"])
        XCTAssertEqual(sections[1].items.map(\.id), ["view:home", "view:p1"])
        XCTAssertEqual(sections[2].items.map(\.id), ["new", "new-home"])
    }

    func testAllLeavesProjectsOutWhenThereIsNoProject() throws {
        let sections = SearchRules.sections(.all, index: SessionIndex(), archived: [], query: "")
        XCTAssertEqual(sections.map(\.title), ["Recents", "Actions"])
    }

    func testRecentsStopAtEight() throws {
        let rows = (1...12).map { #"{"id": "r\#($0)", "title": "T\#($0)", "lastActivityAt": \#($0 * 10)}"# }.joined(separator: ",")
        let ix = try index(#"{"ungrouped": [\#(rows)]}"#)
        XCTAssertEqual(SearchRules.sections(.all, index: ix, archived: [], query: "")[0].items.count, 8)
    }

    func testWordsRankProjectsGroupsSessionsThenSubSessionsThenArchived() throws {
        let archived = [SessionRow(id: "old", title: "Release archive", archived: true)]
        let sections = SearchRules.sections(.all, index: try index(sample), archived: archived, query: "release")
        XCTAssertEqual(sections.map(\.title), ["Projects", "Groups", "Sessions", "Sub sessions", "Archived"])
        XCTAssertEqual(ids(sections), [[], ["group:g-p1"], ["a"], ["kid"], ["old"]])
    }

    func testEveryWordMustMatchAndAProjectNameFindsTheProject() throws {
        let ix = try index(sample)
        XCTAssertEqual(ids(SearchRules.sections(.all, index: ix, archived: [], query: "plan release"))[2], ["a"])
        XCTAssertEqual(ids(SearchRules.sections(.all, index: ix, archived: [], query: "alp"))[0], ["view:p1"])
    }

    func testSessionsAreCappedAtFifty() throws {
        let rows = (1...70).map { #"{"id": "r\#($0)", "title": "match \#($0)", "lastActivityAt": \#($0)}"# }.joined(separator: ",")
        let ix = try index(#"{"ungrouped": [\#(rows)]}"#)
        let sections = SearchRules.sections(.all, index: ix, archived: [], query: "match")
        XCTAssertEqual(sections[2].items.count, 50)
        XCTAssertEqual(sections[2].items.first?.id, "r70")
    }

    func testEachChipMirrorsItsSections() throws {
        let ix = try index(sample)
        XCTAssertEqual(SearchRules.sections(.projects, index: ix, archived: [], query: "").map(\.title), ["Projects"])
        XCTAssertEqual(ids(SearchRules.sections(.groups, index: ix, archived: [], query: "")), [["group:g-home", "group:g-p1"]])
        // Sessions leaves routine runs out.
        XCTAssertEqual(ids(SearchRules.sections(.sessions, index: ix, archived: [], query: "")), [["z", "kid", "b", "a"]])
        XCTAssertEqual(SearchRules.sections(.sessions, index: ix, archived: [], query: "release").map(\.title), ["Sessions", "Sub sessions"])
        let routines = SearchRules.sections(.routines, index: ix, archived: [], query: "")
        // With no words the Manage routines action matches too, as on the page.
        XCTAssertEqual(routines.map(\.title), ["Actions", "Routines"])
        if case .session(let s) = routines[1].items[0].content { XCTAssertEqual(s.runs, 2); XCTAssertEqual(s.row.title, "x") } else { XCTFail("not a session") }
        XCTAssertEqual(SearchRules.sections(.routines, index: ix, archived: [], query: "manage").map(\.title), ["Actions", "Routines"])
        XCTAssertEqual(SearchRules.sections(.archived, index: ix, archived: [SessionRow(id: "x", archived: true)], query: "").map { $0.items.count }, [1])
    }

    func testScheduledChipListsWhatHomeShowsAndFiltersTheFixedActions() throws {
        let json = #"[{"id": "s1", "title": "Morning run", "status": "pending", "at": "2030-01-02T03:04"}, {"id": "s2", "title": "Done one", "status": "started"}]"#
        let list = try JSONDecoder().decode([ScheduledSummary].self, from: Data(json.utf8))
        let sections = SearchRules.sections(.scheduled, index: SessionIndex(), archived: [], query: "", scheduled: list)
        XCTAssertEqual(ids(sections), [["manage-scheduled", "new-scheduled"], ["scheduled:s1"]])
        XCTAssertEqual(ids(SearchRules.sections(.scheduled, index: SessionIndex(), archived: [], query: "morning", scheduled: list)), [[], ["scheduled:s1"]])
        if case .action(let a) = sections[1].items[0].content { XCTAssertEqual(a.target, .scheduledForm("s1")) } else { XCTFail("not an action") }
    }

    func testAGroupsMetaAndLampCountItsOwnChat() throws {
        let groups = SearchRules.sections(.groups, index: try index(sample), archived: [], query: "")[0].items
        guard case .group(let train) = groups[1].content, case .group(let docs) = groups[0].content else { return XCTFail("not groups") }
        XCTAssertEqual(train.meta, "Group in Alpha · needs you")
        XCTAssertEqual(train.count, 1)
        XCTAssertEqual(docs.meta, "Group in Home")
        XCTAssertEqual(docs.count, 3)
    }

    func testAViewsMetaAndCount() throws {
        let projects = SearchRules.sections(.projects, index: try index(sample), archived: [], query: "")[0].items
        guard case .view(let home) = projects[0].content, case .view(let alpha) = projects[1].content else { return XCTFail("not views") }
        XCTAssertEqual(home.meta, "Everything outside projects")
        XCTAssertNil(home.count)
        XCTAssertEqual(alpha.meta, "Project · needs you")
        XCTAssertEqual(alpha.count, 1)
    }

    func testPullReferencesReadTheFormsPeoplePaste() {
        XCTAssertEqual(SearchRules.pullReference("7969"), SearchRules.PullReference(number: 7969, repo: nil))
        XCTAssertEqual(SearchRules.pullReference("#7969"), SearchRules.PullReference(number: 7969, repo: nil))
        XCTAssertEqual(SearchRules.pullReference("pull/7969"), SearchRules.PullReference(number: 7969, repo: nil))
        XCTAssertEqual(SearchRules.pullReference("https://github.com/Acme/Web/pull/12/files?x=1"), SearchRules.PullReference(number: 12, repo: "Acme/Web"))
        XCTAssertEqual(SearchRules.pullReference("github.com/acme/web/pull/12#top"), SearchRules.PullReference(number: 12, repo: "acme/web"))
        for word in ["0", "007", "12abc", "release", "https://github.com/acme/web/issues/12"] { XCTAssertNil(SearchRules.pullReference(word), word) }
    }

    func testALinkMatchesOnTheWholeNumberAndTheRepoIgnoringCase() {
        let link = "Acme/Web#796"
        XCTAssertTrue(SearchRules.linkMatches(link, SearchRules.PullReference(number: 796, repo: nil)))
        XCTAssertFalse(SearchRules.linkMatches(link, SearchRules.PullReference(number: 79, repo: nil)))
        XCTAssertTrue(SearchRules.linkMatches(link, SearchRules.PullReference(number: 796, repo: "acme/web")))
        XCTAssertFalse(SearchRules.linkMatches(link, SearchRules.PullReference(number: 796, repo: "acme/api")))
    }

    func testAPullRequestWordFindsTheSessionThatLinksItAndListsTheLink() throws {
        let ix = try index(sample)
        let links = ["a": ["acme/web#42", "acme/web#43"], "z": ["acme/api#42"]]
        let sections = SearchRules.sections(.all, index: ix, archived: [], query: "#42", links: links)
        XCTAssertEqual(ids(sections)[2], ["z", "a"])
        guard case .session(let first) = sections[2].items[1].content else { return XCTFail("not a session") }
        XCTAssertEqual(first.pulls, ["acme/web#42"])
        XCTAssertEqual(ids(SearchRules.sections(.all, index: ix, archived: [], query: "acme/web#42", links: links))[2], [])
        let byAddress = SearchRules.sections(.all, index: ix, archived: [], query: "https://github.com/acme/web/pull/42", links: links)
        XCTAssertEqual(ids(byAddress)[2], ["a"])
    }

    func testEmptyTexts() {
        XCTAssertEqual(SearchRules.emptyText(.all, query: "zzzz"), "Nothing matches.")
        XCTAssertEqual(SearchRules.emptyText(.groups, query: ""), "No groups yet.")
        XCTAssertEqual(SearchRules.emptyText(.groups, query: "x"), "Nothing matches.")
        XCTAssertEqual(SearchRules.emptyText(.all, query: "#42", reading: true), "Nothing matches yet. Still reading the pull requests in your sessions.")
        XCTAssertEqual(SearchRules.emptyText(.all, query: "release", reading: true), "Nothing matches.")
    }

    func testPullLinksDecodeLeniently() throws {
        let full = try JSONDecoder().decode(PullLinks.self, from: Data(#"{"links": {"a": ["x/y#1"]}, "reading": true}"#.utf8))
        XCTAssertEqual(full, PullLinks(links: ["a": ["x/y#1"]], reading: true))
        XCTAssertEqual(try JSONDecoder().decode(PullLinks.self, from: Data("{}".utf8)), PullLinks())
    }

    func testArchivedRowsKeepWhenTheyWereArchived() throws {
        let row = try JSONDecoder().decode(SessionRow.self, from: Data(#"{"id": "a", "archived": true, "archivedAt": 5000}"#.utf8))
        XCTAssertEqual(row.archivedAt, Date(timeIntervalSince1970: 5))
    }
}
