import XCTest
@testable import GhostShellKit

final class GroupStatusRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private func row(_ id: String, _ state: SessionState = .idle, dot: SessionDot? = nil, hours: Double = 100, parent: String? = nil, cwd: String = "", branch: String = "", archived: Bool = false) -> SessionRow {
        SessionRow(id: id, title: id, cwd: cwd, branch: branch, state: state, dot: dot, lastActivityAt: now.addingTimeInterval(-hours * 3600), archived: archived, parent: parent)
    }

    func testBucketsGoNewestFirstWithTiesById() {
        let found = GroupRules.buckets([row("b", hours: 1), row("a", hours: 1), row("c", hours: 2), row("w", .waiting), row("z", hours: 90)], now: now)
        XCTAssertEqual(found[.recent]?.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(found[.needs]?.map(\.id), ["w"])
        XCTAssertEqual(found[.idle]?.map(\.id), ["z"])
    }

    func testTheSummaryCountsIdleAndArchivedAsMore() {
        let rows = [row("a", .waiting), row("b", .waiting), row("c", .working), row("d", hours: 1), row("e")]
        XCTAssertEqual(GroupRules.statusSummary(GroupRules.buckets(rows, now: now), archived: 3), "2 need you · 1 working · 1 recent · 4 more")
        XCTAssertEqual(GroupRules.statusSummary(GroupRules.buckets([row("a", .waiting)], now: now), archived: 0), "1 needs you")
        XCTAssertEqual(GroupRules.statusSummary(GroupRules.buckets([], now: now), archived: 0), "No sessions yet")
        XCTAssertEqual(GroupRules.statusSummary(GroupRules.buckets([], now: now), archived: 7), "7 more")
    }

    func testMembersIncludeTheSessionsNestedUnderEach() {
        let kid = row("kid", parent: "head")
        let head = SessionRow(id: "head", title: "head", children: [kid])
        XCTAssertEqual(GroupRules.members(of: GroupTarget(id: "g", name: "G", isSection: false, chat: nil, sessions: [head])).map(\.id), ["head", "kid"])
    }

    func testAFoldIsKeptOnlyWhileFlipped() {
        let once = GroupRules.flipped([], "g")
        XCTAssertEqual(once, ["g"])
        XCTAssertEqual(GroupRules.flipped(once, "g"), [])
        XCTAssertEqual(GroupRules.flipped(once, "h"), ["g", "h"])
    }

    func testAMemberLineHasFolderBranchAndStateButNoStateOnceArchived() {
        XCTAssertEqual(GroupRules.memberMeta(row("a", .waiting, cwd: "/work/app", branch: "main"), home: "/home/me"), "work/app · main · needs you")
        XCTAssertEqual(GroupRules.memberMeta(row("a", .idle, dot: .error, cwd: "/home/me"), home: "/home/me"), "Failed")
        XCTAssertEqual(GroupRules.memberMeta(row("a", .waiting, cwd: "/work/app", archived: true), home: "/home/me"), "work/app")
    }

    func testShowMoreAddsTheNextHundredOrWhatIsLeft() {
        XCTAssertEqual(GroupRules.showMore(total: 100, limit: 100), 0)
        XCTAssertEqual(GroupRules.showMore(total: 130, limit: 100), 30)
        XCTAssertEqual(GroupRules.showMore(total: 350, limit: 100), 100)
        XCTAssertEqual(GroupRules.showMore(total: 350, limit: 300), 50)
    }

    func testTheFocusGoesToTheChildrenThenTheNextCardThenThePreviousOne() {
        let rows = [row("a"), row("b"), row("kid", parent: "b"), row("deep", parent: "kid"), row("c")]
        let drawn = rows
        XCTAssertEqual(GroupRules.landing(after: "b", drawn: drawn, rows: rows), ["kid", "c", "a"])
        XCTAssertEqual(GroupRules.landing(after: "a", drawn: [rows[0], rows[1], rows[4]], rows: rows), ["b"])
        XCTAssertEqual(GroupRules.landing(after: "c", drawn: [rows[0], rows[4]], rows: rows), ["a"])
        XCTAssertEqual(GroupRules.landing(after: "a", drawn: [rows[0]], rows: rows), [])
    }

    func testTheNextCardSkipsTheArchivedCardsOwnSubCards() {
        let rows = [row("a"), row("kid", parent: "a"), row("b")]
        XCTAssertEqual(GroupRules.landing(after: "a", drawn: rows, rows: rows), ["kid", "b"])
        XCTAssertEqual(GroupRules.landing(after: "a", drawn: [rows[0], rows[1]], rows: [rows[0], rows[1]]), ["kid"])
    }

    func testAGroupReadsItsArchivedCount() throws {
        let group = try JSONDecoder().decode(SessionGroup.self, from: Data(#"{"id":"g","name":"G","archived":12,"sessions":[]}"#.utf8))
        XCTAssertEqual(group.archived, 12)
        let none = try JSONDecoder().decode(SessionGroup.self, from: Data(#"{"id":"g","name":"G","sessions":[]}"#.utf8))
        XCTAssertEqual(none.archived, 0)
    }
}
