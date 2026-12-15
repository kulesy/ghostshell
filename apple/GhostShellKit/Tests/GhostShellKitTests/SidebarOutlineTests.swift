import XCTest
@testable import GhostShellKit

final class SidebarOutlineTests: XCTestCase {
    private func row(_ id: String, _ title: String, dot: SessionDot? = nil, state: SessionState = .idle, children: [SessionRow] = [], at: Double = 0, cwd: String = "", branch: String = "", routine: String? = nil) -> SessionRow {
        SessionRow(id: id, title: title, cwd: cwd, branch: branch, state: state, dot: dot, lastActivityAt: at > 0 ? Date(timeIntervalSince1970: at) : nil, routine: routine, children: children)
    }

    private func index(_ json: String) throws -> SessionIndex { try JSONDecoder().decode(SessionIndex.self, from: Data(json.utf8)) }

    // Home has a group, a project has another, a routine has two sub-headings, and one family is nested.
    private let sample = """
    {
      "projects": [{"id": "p1", "name": "Alpha"}, {"id": "p2", "name": "Beta"}],
      "pinned": [{"id": "pin", "title": "Pinned one"}],
      "groups": [
        {"id": "g-z", "name": "Zed", "project": null, "sessions": [
          {"id": "b", "title": "banana"}, {"id": "a2", "title": "Apple"}, {"id": "none", "title": "Untitled session"},
          {"id": "a1", "title": "Apple"}, {"title": "bad"},
          {"id": "fam", "title": "Cherry", "children": [{"id": "k2", "title": "zulu", "parent": "fam"}, {"id": "k1", "title": "alpha", "parent": "fam"}]}]},
        {"id": "g-a", "name": "Alpha group", "project": "p1", "sessions": [{"id": "pa", "title": "In the project"}]},
        {"id": "g-gone", "name": "Lost", "project": "deleted", "sessions": []},
        {"id": "g-empty", "name": "Empty", "project": "p2", "sessions": []}
      ],
      "routines": [
        {"name": "r-b", "title": "Backup", "latest": {"id": "rb1", "title": "x", "routine": "r-b"}, "earlier": [{"id": "rb0"}, {"id": "ra0"}]},
        {"name": "r-a", "heading": "Weekly", "latest": {"id": "ra1", "title": "Audit", "routine": "r-a"}, "earlier": []},
        {"name": "r-c", "heading": "10 Daily", "title": "Check", "latest": {"id": "rc1", "title": "y"}, "earlier": []},
        {"name": "r-d", "heading": "2 Daily", "title": "Deploy", "latest": {"id": "rd1", "title": "z"}, "earlier": []}
      ],
      "started": [{"id": "s1", "title": "Started"}],
      "ungrouped": [], "other": [{"id": "o1", "title": "Terminal"}]
    }
    """

    private let startSample = """
    {"projects": [{"id": "p1", "name": "One"}],
     "pinned": [{"id": "pin", "title": "Pinned one", "cwd": "/pin", "pinned": true}],
     "groups": [
       {"id": "g-a", "name": "Alpha", "project": "p1", "sessions": [{"id": "pa", "title": "In the project", "cwd": "/a", "group": "g-a", "children": [{"id": "kid", "title": "Kid", "cwd": "/kid", "parent": "pa", "group": "g-a"}]}]},
       {"id": "g-b", "name": "Beta", "project": "p1", "sessions": []},
       {"id": "g-home", "name": "Home group", "sessions": [{"id": "ph", "title": "In Home", "cwd": "/h", "group": "g-home"}]}
     ],
     "started": [{"id": "st", "title": "Loose", "cwd": "/loose"}, {"id": "nocwd", "title": "No folder"}]}
    """

    func testNewSessionStartsBesideAnOpenSessionInAProject() throws {
        let ix = try index(startSample)
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .session("pa"), view: nil), .init(beside: "pa"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .session("kid"), view: nil), .init(beside: "kid"), "a nested session starts beside itself, in its family's group")
        XCTAssertEqual(OrganiseRules.besideStart(ix, "kid")?.group, "g-a")
        XCTAssertEqual(OrganiseRules.besideStart(ix, "kid")?.cwd, "/kid")
    }

    func testNewSessionFromAGroupChatOrTheOpenProjectsFirstGroup() throws {
        let ix = try index(startSample)
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .group("g-b"), view: nil), .init(group: "g-b"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: nil, view: "p1"), .init(group: "g-a"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .session("ph"), view: "p1"), .init(group: "g-a"), "a session in Home is not beside, and the open project has a first group")
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .group("g-home"), view: "p1"), .init(group: "g-a"))
    }

    func testNewSessionInHomeStartsBesideAFolderedSessionOrNowhere() throws {
        let ix = try index(startSample)
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .session("ph"), view: nil), .init(beside: "ph"), "Home's group gives the folder alone")
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .session("pin"), view: nil), .init(beside: "pin"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .session("nocwd"), view: nil), .init(), "no folder, so nothing to start beside")
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .group("g-home"), view: nil), .init())
        XCTAssertEqual(SidebarOutline.newStart(ix, at: nil, view: nil), .init())
        XCTAssertEqual(SidebarOutline.newStart(ix, at: nil, view: "deleted"), .init(), "a project the index no longer has shows Home")
    }

    func testNewSessionPageStaysUnlessTheOpenProjectHasAFirstGroup() throws {
        let ix = try index(startSample)
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .newSession(.init(parent: "pa")), view: "p1"), .init(parent: "pa"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .newSession(.init(group: "g-b")), view: nil), .init(group: "g-b"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .newSession(.init(beside: "pa")), view: "p1"), .init(beside: "pa"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .newSession(.init()), view: "p1"), .init(group: "g-a"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .newSession(.init(group: "g-home")), view: "p1"), .init(group: "g-a"))
        XCTAssertEqual(SidebarOutline.newStart(ix, at: .newSession(.init(group: "g-home")), view: nil), .init(group: "g-home"))
    }

    func testOrdersAToZWithUntitledLastAndTiesByIdAndKeepsServerOrderOfGroups() throws {
        let home = SidebarOutline.sections(try index(sample), view: nil)
        let zed = try XCTUnwrap(home.first { $0.id == "g-z" })
        XCTAssertEqual(zed.rows.map(\.id), ["a1", "a2", "b", "fam", "none"])
        XCTAssertEqual(zed.rows.first { $0.id == "fam" }?.children.map(\.id), ["k1", "k2"])
        XCTAssertEqual(home.filter { $0.kind == .group }.map(\.id), ["g-z", "g-gone"])
    }

    func testHomeSectionsInOrderAndHideWhenEmptyExceptGroups() throws {
        let home = SidebarOutline.sections(try index(sample), view: nil)
        XCTAssertEqual(home.map(\.id), ["routines", "pinned", "g-z", "g-gone", "started", "other"])
        let bare = SidebarOutline.sections(try index(#"{"groups": [{"id": "g", "name": "G", "sessions": []}]}"#), view: nil)
        XCTAssertEqual(bare.map(\.id), ["g"])
        XCTAssertEqual(bare.first?.count, 0)
    }

    func testProjectViewHasPinnedAndItsGroupsOnlyAndAMissingProjectIsHome() throws {
        let ix = try index(sample)
        XCTAssertEqual(SidebarOutline.sections(ix, view: "p1").map(\.id), ["pinned", "g-a"])
        XCTAssertEqual(SidebarOutline.sections(ix, view: "p2").map(\.id), ["pinned", "g-empty"])
        XCTAssertEqual(SidebarOutline.sections(ix, view: "deleted"), SidebarOutline.sections(ix, view: nil))
        XCTAssertNil(SidebarOutline.view("deleted", in: ix))
        XCTAssertEqual(SidebarOutline.view("p2", in: ix), "p2")
        XCTAssertFalse(SidebarOutline.hasNoGroups(ix, view: "p1"))
        let none = try index(#"{"projects": [{"id": "p", "name": "P"}]}"#)
        XCTAssertTrue(SidebarOutline.hasNoGroups(none, view: "p"))
        XCTAssertFalse(SidebarOutline.hasNoGroups(none, view: nil))
        XCTAssertTrue(SidebarOutline.sections(none, view: "p").isEmpty)
    }

    func testCountsIncludeChildrenAndRoutinesCountRoutines() throws {
        let home = SidebarOutline.sections(try index(sample), view: nil)
        XCTAssertEqual(home.first { $0.id == "g-z" }?.count, 7)
        XCTAssertEqual(home.first { $0.id == "routines" }?.count, 4)
        XCTAssertEqual(home.first { $0.id == "pinned" }?.count, 1)
    }

    func testRoutinesAreOrderedByTheirTitleWithHeadingsByNameAndEarlierRunsKeepServerOrder() throws {
        let routines = try XCTUnwrap(SidebarOutline.sections(try index(sample), view: nil).first)
        XCTAssertEqual(routines.buckets.map(\.id), ["routines-loose", "routine-heading:2 Daily", "routine-heading:10 Daily", "routine-heading:Weekly"])
        let loose = try XCTUnwrap(routines.buckets.first)
        XCTAssertEqual(loose.routines.map(\.id), ["r-b"])
        XCTAssertEqual(loose.routines.first?.latest.title, "Backup")
        XCTAssertEqual(loose.routines.first?.earlier.map(\.id), ["rb0", "ra0"])
        XCTAssertEqual(routines.buckets.last?.routines.first?.latest.title, "Audit")
    }

    func testIdleRoutinesJoinTheirBucketsCountAndKeepRoutinesVisibleAlone() throws {
        let idle = [IdleRoutine(id: "i1", title: "Zeta"), IdleRoutine(id: "i2", title: "Alpha", heading: "Weekly"), IdleRoutine(id: "i3", title: "New", heading: "Monthly"), IdleRoutine(id: "r-b", title: "Backup")]
        let routines = try XCTUnwrap(SidebarOutline.sections(try index(sample), view: nil, idleRoutines: idle).first)
        XCTAssertEqual(routines.count, 7)
        XCTAssertEqual(routines.buckets.map(\.id), ["routines-loose", "routine-heading:2 Daily", "routine-heading:10 Daily", "routine-heading:Monthly", "routine-heading:Weekly"])
        XCTAssertEqual(routines.buckets.first?.idle.map(\.id), ["i1"], "a routine that already has runs is not drawn twice")
        XCTAssertEqual(routines.buckets.last?.idle.map(\.id), ["i2"])
        let alone = SidebarOutline.sections(SessionIndex(), view: nil, idleRoutines: [IdleRoutine(id: "i1", title: "Zeta", heading: "Weekly")])
        XCTAssertEqual(alone.map(\.id), ["routines"])
        XCTAssertEqual(alone.first?.count, 1)
        XCTAssertEqual(alone.first?.buckets.map(\.id), ["routine-heading:Weekly"])
        XCTAssertTrue(SidebarOutline.sections(SessionIndex(), view: nil).isEmpty)
    }

    func testIdleRoutinesSortNumericallyIgnoringCaseWithTiesById() throws {
        let idle = [IdleRoutine(id: "a", title: "Job 10"), IdleRoutine(id: "c", title: "job 2"), IdleRoutine(id: "b", title: "Job 2")]
        let routines = try XCTUnwrap(SidebarOutline.sections(SessionIndex(), view: nil, idleRoutines: idle).first)
        XCTAssertEqual(routines.buckets.first?.idle.map(\.id), ["b", "c", "a"])
    }

    func testARoutineWhoseOnlyRunIsPinnedOrGroupedIsNotIdle() throws {
        let ix = try index(#"{"pinned": [{"id": "p", "routine": "nightly"}], "groups": [{"id": "g", "name": "G", "project": null, "sessions": [{"id": "r", "routine": "weekly"}]}]}"#)
        let idle = [IdleRoutine(id: "nightly", title: "Nightly"), IdleRoutine(id: "weekly", title: "Weekly")]
        XCTAssertEqual(SidebarOutline.sections(ix, view: nil, idleRoutines: idle).map(\.id), ["pinned", "g"], "no Routines section, since neither routine is idle")
    }

    func testHolderNamesTheViewThatHoldsASession() throws {
        let ix = try index(sample)
        XCTAssertEqual(SidebarOutline.holder(of: "pa", in: ix), .view("p1"))
        XCTAssertEqual(SidebarOutline.holder(of: "k1", in: ix), .view(nil))
        XCTAssertEqual(SidebarOutline.holder(of: "rb0", in: ix), .view(nil))
        XCTAssertEqual(SidebarOutline.holder(of: "pin", in: ix), .everyView)
        XCTAssertEqual(SidebarOutline.holder(of: "missing", in: ix), .none)
    }

    func testAFoldedFamilyTakesTheMostUrgentNestedMark() {
        let head = row("h", "Head", dot: .ready, children: [row("a", "A", dot: .running, state: .working), row("b", "B", dot: .awaiting), row("c", "C", state: .waiting)])
        let note = SidebarOutline.familyNote(head)
        XCTAssertEqual(note.dot, .awaiting)
        XCTAssertEqual(note.label, "3 nested sessions, 2 waiting on you")
        XCTAssertEqual(SidebarOutline.familyNote(row("h", "H", dot: .awaiting, children: [row("a", "A", dot: .ready)])), FamilyNote(dot: nil, label: "1 nested session"))
        XCTAssertEqual(SidebarOutline.familyNote(row("h", "H", children: [row("a", "A", state: .working)])).label, "1 nested session, 1 working")
        XCTAssertEqual(SidebarOutline.familyNote(row("h", "H", children: [row("a", "A", dot: .running)])).label, "1 nested session, some working")
        XCTAssertEqual(SidebarOutline.familyNote(row("h", "H", children: [row("a", "A", state: .working), row("b", "B", dot: .running), row("c", "C", state: .working)])).label, "3 nested sessions, 2 working")
        XCTAssertEqual(SidebarOutline.familyNote(row("h", "H", children: [row("a", "A", dot: .error)])).label, "1 nested session, some failed")
        XCTAssertEqual(SidebarOutline.familyNote(row("h", "H", children: [row("a", "A", dot: .ready)])).label, "1 nested session, some unread")
    }

    func testRankOrdersTheMarksAndIgnoresArchivedRows() {
        let ranks = [nil, SessionDot.ready, .running, .error, .awaiting].map { SidebarOutline.rank(row("x", "x", dot: $0)) }
        XCTAssertEqual(ranks, [0, 1, 2, 3, 4])
        var old = row("x", "x", dot: .awaiting)
        old.archived = true
        XCTAssertEqual(SidebarOutline.rank(old), 0)
    }

    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let en = Locale(identifier: "en_US")
    // Sunday 8 Nov 2026, 15:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_794_150_000)

    func testWhenReadsLikeThePage() {
        func when(_ ago: Double?) -> String { SidebarOutline.when(ago.map { now.addingTimeInterval(-$0) }, now: now, calendar: calendar, locale: en) }
        XCTAssertEqual(when(nil), "")
        XCTAssertEqual(when(30), "now")
        XCTAssertEqual(when(5 * 60), "5 min")
        XCTAssertEqual(when(59.5 * 60), "60 min")
        XCTAssertEqual(when(3 * 3600).replacingOccurrences(of: "\u{202F}", with: " "), "12:00 PM")
        XCTAssertEqual(when(18 * 3600), "Yesterday")
        XCTAssertEqual(when(3 * 86400), "Thu")
        XCTAssertTrue(["Oct 29", "29 Oct"].contains(when(10 * 86400)))
    }

    func testDuration() {
        XCTAssertEqual(SidebarOutline.duration(ms: -5), "0s")
        XCTAssertEqual(SidebarOutline.duration(ms: 7_900), "7s")
        XCTAssertEqual(SidebarOutline.duration(ms: 125_000), "2m 05s")
        XCTAssertEqual(SidebarOutline.duration(ms: 3_900_000), "1h 05m")
    }

    func testFolderName() {
        let home = "/Users/eli"
        XCTAssertEqual(SidebarOutline.folderName("/Users/eli/Projects/agent-chat/.claude/worktrees/swift-sidebar", home: home), "agent-chat")
        XCTAssertEqual(SidebarOutline.folderName("/Users/eli", home: home), "")
        XCTAssertEqual(SidebarOutline.folderName("/Users/eli/Projects", home: home), "~/Projects")
        XCTAssertEqual(SidebarOutline.folderName("/Users/eli/Projects/tinacms/docs", home: home), "tinacms/docs")
        XCTAssertEqual(SidebarOutline.folderName("/srv/app", home: home), "srv/app")
        XCTAssertEqual(SidebarOutline.folderName("", home: home), "")
    }

    func testTooltipJoinsFolderBranchMarkAndTime() {
        let r = row("t", "Title", dot: .awaiting, at: now.timeIntervalSince1970 - 300, cwd: "/Users/eli/Projects/web", branch: "main")
        XCTAssertEqual(SidebarOutline.tooltip(r, home: "/Users/eli", now: now, calendar: calendar, locale: en), "Projects/web · main · Needs input · 5 min")
        let earlier = row("e", "5 min", at: now.timeIntervalSince1970 - 300)
        XCTAssertEqual(SidebarOutline.tooltip(earlier, home: "/h", now: now, calendar: calendar, locale: en), "")
    }

    func testSearchMatchesEveryWordInTitleCwdBranchAndRoutineNewestFirst() throws {
        let ix = SessionIndex(started: [
            row("old", "Fix upload", at: 100, cwd: "/work/site", branch: "main"),
            row("new", "Tidy", at: 300, cwd: "/work/site", branch: "fix/upload"),
            row("run", "Nightly", at: 200, routine: "upload-check"),
            row("miss", "Other", at: 400, cwd: "/work/site"),
        ])
        XCTAssertEqual(SidebarOutline.search("UPLOAD", in: ix, archived: []).sessions.map(\.id), ["new", "run", "old"])
        XCTAssertEqual(SidebarOutline.search("upload site", in: ix, archived: []).sessions.map(\.id), ["new", "old"])
        XCTAssertTrue(SidebarOutline.search("   ", in: ix, archived: []).sessions.isEmpty)
        let archived = [row("a1", "Old upload"), row("a2", "Old thing")]
        XCTAssertEqual(SidebarOutline.search("upload", in: ix, archived: archived).archived.map(\.id), ["a1"])
    }

    func testSearchSplitsSubSessionsIntoTheirOwnList() {
        let kids = (0..<60).map { SessionRow(id: "k\($0)", title: "match kid", lastActivityAt: Date(timeIntervalSince1970: Double($0 + 1)), parent: "h") }
        let head = SessionRow(id: "h", title: "match head", lastActivityAt: Date(timeIntervalSince1970: 1), children: kids)
        let hits = SidebarOutline.search("match", in: SessionIndex(started: [head]), archived: [])
        XCTAssertEqual(hits.sessions.map(\.id), ["h"])
        XCTAssertEqual(hits.subSessions.count, 50)
        XCTAssertEqual(hits.subSessions.first?.id, "k59")
    }

    func testViewLampCountAndOthersWaiting() throws {
        let ix = try index("""
        {"projects": [{"id": "p1", "name": "A"}, {"id": "p2", "name": "B"}],
         "pinned": [{"id": "pin", "state": "waiting"}],
         "groups": [{"id": "g1", "name": "G", "project": "p1", "sessions": [{"id": "a", "state": "waiting", "children": [{"id": "b"}]}]},
                    {"id": "g2", "name": "H", "project": "p2", "sessions": [{"id": "c", "state": "working"}]}],
         "started": [{"id": "s", "state": "idle"}]}
        """)
        XCTAssertEqual(SidebarOutline.lamp(of: "p1", in: ix), .waiting)
        XCTAssertEqual(SidebarOutline.lamp(of: "p2", in: ix), .working)
        XCTAssertNil(SidebarOutline.lamp(of: nil, in: ix), "pinned rows light no view")
        XCTAssertEqual(SidebarOutline.count(of: "p1", in: ix), 2)
        XCTAssertEqual(SidebarOutline.othersLamp(shown: nil, in: ix), .waiting)
        XCTAssertNotEqual(SidebarOutline.othersLamp(shown: "p1", in: ix), .waiting)
        XCTAssertEqual(SidebarOutline.othersLamp(shown: nil, in: ix), .waiting, "waiting outranks working")
        XCTAssertEqual(SidebarOutline.othersLamp(shown: "p1", in: ix), .working)
        XCTAssertNil(SidebarOutline.othersLamp(shown: "p2", in: try index(#"{"projects": [{"id": "p2", "name": "B"}]}"#)))
    }

    // Deploy has two runs and is in project p1, Backup has a run on Home, Gone is homed in a project the list no longer has, and Idle1 and Idle2 never ran.
    private let homed = """
    {"projects": [{"id": "p1", "name": "A"}, {"id": "p2", "name": "B"}],
     "features": {"routineProjects": true},
     "routineProjects": {"deploy": "p1", "gone": "deleted", "idle1": "p1", "idle2": "p2"},
     "pinned": [{"id": "pin", "title": "Pinned one"}],
     "groups": [{"id": "g1", "name": "G", "project": "p1", "sessions": [{"id": "a", "children": [{"id": "b"}]}]}],
     "routines": [
       {"name": "deploy", "title": "Deploy", "latest": {"id": "d2", "title": "x", "routine": "deploy", "state": "waiting", "children": [{"id": "dk", "parent": "d2"}]}, "earlier": [{"id": "d1", "routine": "deploy"}]},
       {"name": "backup", "title": "Backup", "latest": {"id": "b1", "title": "y", "routine": "backup"}, "earlier": []},
       {"name": "gone", "title": "Gone", "latest": {"id": "g9", "title": "z", "routine": "gone"}, "earlier": []}]}
    """
    private let idle = [IdleRoutine(id: "idle1", title: "One"), IdleRoutine(id: "idle2", title: "Two"), IdleRoutine(id: "idle3", title: "Three")]

    func testARoutineAndItsRunsShowInItsProjectAndHomeKeepsTheRest() throws {
        let ix = try index(homed)
        let project = SidebarOutline.sections(ix, view: "p1", idleRoutines: idle)
        XCTAssertEqual(project.map(\.id), ["routines", "pinned", "g1"], "Routines sits first, above Pinned, as on Home")
        let bucket = try XCTUnwrap(project.first?.buckets.first)
        XCTAssertEqual(bucket.routines.map(\.id), ["deploy"])
        XCTAssertEqual(bucket.idle.map(\.id), ["idle1"])
        XCTAssertEqual(project.first?.count, 2)
        let home = SidebarOutline.sections(ix, view: nil, idleRoutines: idle)
        XCTAssertEqual(home.first?.buckets.flatMap(\.routines).map(\.id).sorted(), ["backup", "gone"], "a project the list lost reads as Home")
        XCTAssertEqual(home.first?.buckets.flatMap(\.idle).map(\.id), ["idle3"])
        XCTAssertNil(SidebarOutline.sections(ix, view: "p2").first { $0.kind == .routines }, "a project with no routine shows no Routines section")
        XCTAssertEqual(SidebarOutline.sections(ix, view: "p2", idleRoutines: idle).first?.buckets.first?.idle.map(\.id), ["idle2"])
    }

    func testAServerWithoutRoutineProjectsKeepsEveryRoutineOnHome() throws {
        let ix = try index(#"{"projects": [{"id": "p1", "name": "A"}], "routines": [{"name": "deploy", "latest": {"id": "d1", "routine": "deploy"}, "earlier": []}]}"#)
        XCTAssertTrue(ix.routineProjects.isEmpty)
        XCTAssertFalse(supportsRoutineProjects(ix))
        XCTAssertTrue(supportsRoutineProjects(try index(homed)))
        XCTAssertEqual(SidebarOutline.sections(ix, view: nil).map(\.id), ["routines"])
        XCTAssertTrue(SidebarOutline.sections(ix, view: "p1").isEmpty)
        XCTAssertEqual(SidebarOutline.count(of: "p1", in: ix), 0)
    }

    func testAProjectCountsEachRoutineOnceAndItsIdleOnesToo() throws {
        let ix = try index(homed)
        XCTAssertEqual(SidebarOutline.count(of: "p1", in: ix), 3, "two group sessions and one routine with two runs")
        XCTAssertEqual(SidebarOutline.count(of: "p1", in: ix, idleRoutines: idle), 4)
        XCTAssertEqual(SidebarOutline.count(of: "p2", in: ix, idleRoutines: idle), 1)
        XCTAssertEqual(SidebarOutline.count(of: "p2", in: ix), 0)
    }

    func testARoutineRunIsHeldAndLitInItsRoutinesView() throws {
        let ix = try index(homed)
        XCTAssertEqual(SidebarOutline.holder(of: "d1", in: ix), .view("p1"))
        XCTAssertEqual(SidebarOutline.holder(of: "dk", in: ix), .view("p1"), "a nested session follows its parent's routine")
        XCTAssertEqual(SidebarOutline.holder(of: "b1", in: ix), .view(nil))
        XCTAssertEqual(SidebarOutline.holder(of: "g9", in: ix), .view(nil))
        XCTAssertEqual(SidebarOutline.lamp(of: "p1", in: ix), .waiting)
        XCTAssertNil(SidebarOutline.lamp(of: nil, in: ix), "the waiting run is in the project, not Home")
    }

    func testTurnStartIsInWholeSecondsSoTwoPollsOfOneTurnAreEqual() {
        let now = Date(timeIntervalSince1970: 1_000_000.2)
        XCTAssertEqual(SessionRow.turnStart(ms: 5000, now: now), SessionRow.turnStart(ms: 5000.4, now: now.addingTimeInterval(0.1)))
        XCTAssertEqual(SessionRow.turnStart(ms: 5000, now: now).timeIntervalSince1970, 999_995)
    }

    func testNestedWordsAPlural() {
        XCTAssertEqual(SidebarOutline.nested(1), "1 nested session")
        XCTAssertEqual(SidebarOutline.nested(2), "2 nested sessions")
    }

    func testSearchCapsEachListAt50() {
        let many = (0..<80).map { row("s\($0)", "match \($0)", at: Double($0 + 1)) }
        let hits = SidebarOutline.search("match", in: SessionIndex(started: many), archived: many)
        XCTAssertEqual(hits.sessions.count, 50)
        XCTAssertEqual(hits.sessions.first?.id, "s79")
        XCTAssertEqual(hits.archived.count, 50)
        XCTAssertEqual(hits.archived.first?.id, "s0")
    }

    func testNewFieldsAreOptionalSoAnOldServerStillDecodes() throws {
        let old = try index(#"{"groups": [{"id": "g", "name": "G", "sessions": [{"id": "a"}]}], "routines": [{"name": "r", "latest": {"id": "l"}, "earlier": []}]}"#)
        XCTAssertTrue(old.projects.isEmpty)
        XCTAssertNil(old.groups.first?.project)
        XCTAssertNil(old.routines.first?.heading)
        XCTAssertNil(old.groups.first?.sessions.first?.turnStart)
    }

    func testNewFieldsDecodeWhenPresent() throws {
        let ix = try index(#"{"projects": [{"id": "p", "name": "P"}, {"id": "no name"}], "groups": [{"id": "g", "name": "G", "project": "p", "sessions": [{"id": "a", "turnMs": 5000}]}], "routines": [{"name": "r", "heading": "H", "latest": {"id": "l"}, "earlier": []}]}"#)
        XCTAssertEqual(ix.projects, [SessionProject(id: "p", name: "P")])
        XCTAssertEqual(ix.groups.first?.project, "p")
        XCTAssertEqual(ix.routines.first?.heading, "H")
        let start = try XCTUnwrap(ix.groups.first?.sessions.first?.turnStart)
        XCTAssertEqual(Date().timeIntervalSince(start), 5, accuracy: 1)
    }

    func testArchivedListDecodesThroughItsWrapperAndDropsOddEntries() async throws {
        let body = #"{"archived": [{"id": "a", "title": "Old", "cwd": "/x", "branch": "", "routine": null, "state": "idle", "lastActivityAt": 5000, "archivedAt": 6000, "archived": true}, {"title": "no id"}]}"#
        let address = ServerAddress("https://ghost.example.com")!
        let store = MemoryTokenStore()
        await store.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: store, protocols: [ArchivedStub.self])
        ArchivedStub.body = body
        let rows = try await client.archivedSessions()
        XCTAssertEqual(rows.map(\.id), ["a"])
        XCTAssertEqual(rows.first?.archived, true)
        XCTAssertEqual(rows.first?.lastActivityAt, Date(timeIntervalSince1970: 5))
        XCTAssertEqual(ArchivedStub.path, "/api/archived")
    }
}

private final class ArchivedStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = "{}"
    nonisolated(unsafe) static var path = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.path = request.url?.path ?? ""
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
