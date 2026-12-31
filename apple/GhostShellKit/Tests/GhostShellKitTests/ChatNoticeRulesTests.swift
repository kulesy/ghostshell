import XCTest
@testable import GhostShellKit

/// Mirrors the spillLine, pinnedStay and blockedPlan cases of public/ui/account-rules.js and the hold words of public/ui/format.js.
final class ChatNoticeRulesTests: XCTestCase {
    private func accounts(_ json: String) throws -> [Account] { try JSONDecoder().decode(AccountList.self, from: Data(json.utf8)).accounts }
    private func two() throws -> [Account] { try accounts(#"{"accounts":[{"id":"work","name":"Work"},{"id":"home","name":"Home"}]}"#) }

    func testASpillLineNamesBothAccountsAndAddsTheChromeLimit() throws {
        let row = SessionRow(id: "s", account: "home", accountFrom: "session", accountSpill: "work")
        XCTAssertEqual(ChatNoticeRules.spillLine(row, try two()), "Work is out of usage, so this session runs on Home until Work resets.")
        let away = try accounts(#"{"accounts":[{"id":"work","name":"Work"},{"id":"home","name":"Home","chromeOn":"work"}]}"#)
        XCTAssertEqual(ChatNoticeRules.spillLine(row, away), "Work is out of usage, so this session runs on Home until Work resets. Chrome is on Work, so it can't reach Chrome.")
    }

    func testNoSpillLineWithoutASpillOrAnAccountTheListNames() throws {
        XCTAssertEqual(ChatNoticeRules.spillLine(SessionRow(id: "s", account: "home"), try two()), "")
        XCTAssertEqual(ChatNoticeRules.spillLine(SessionRow(id: "s", account: "gone", accountSpill: "work"), try two()), "")
        XCTAssertEqual(ChatNoticeRules.spillLine(nil, try two()), "")
    }

    func testAPinnedSessionSaysItStaysAndAnActiveOneSaysNothing() throws {
        let pinned = SessionRow(id: "s", account: "work", accountFrom: "group")
        XCTAssertEqual(ChatNoticeRules.pinnedStay(pinned, try two()), "This session stays on Work because of a pin, so a switch won't move it. Change the pin to move it.")
        XCTAssertEqual(ChatNoticeRules.pinnedStay(SessionRow(id: "s", account: "work", accountFrom: "active"), try two()), "")
        XCTAssertEqual(ChatNoticeRules.pinnedStay(SessionRow(id: "s", account: "work"), try two()), "")
        XCTAssertTrue(ChatNoticeRules.pinnedStay(SessionRow(id: "s", account: "gone", accountFrom: "session"), try two()).contains("its account"))
    }

    func testASignedOutPinOffersSignInAndAChangeAtTheHolder() throws {
        let blocked = SessionBlock(reason: "signed-out", account: AccountRef(id: "work", name: "Work"), from: "group", pin: .init(kind: "group", id: "g1"), message: "Its group is pinned to Work.")
        let plan = try XCTUnwrap(ChatNoticeRules.blockedPlan(blocked))
        XCTAssertEqual(plan.signIn, AccountRef(id: "work", name: "Work"))
        XCTAssertEqual(plan.change, .init(kind: "group", id: "g1"))
        XCTAssertNil(plan.clear)
        XCTAssertEqual([plan.changeLabel, plan.clearLabel], ["Change the group's pin", "Clear the group's pin"])
    }

    func testARemovedPinOffersAClearAndASessionsOwnPinNamesNoOwner() throws {
        let own = SessionBlock(reason: "removed", from: "session", pin: .init(kind: "session", id: "s"), message: "Gone.")
        let plan = try XCTUnwrap(ChatNoticeRules.blockedPlan(own))
        XCTAssertEqual(plan.clear, .init(kind: "session", id: "s"))
        XCTAssertNil(plan.signIn)
        XCTAssertNil(plan.change)
        XCTAssertEqual(plan.clearLabel, "Clear the pin")
        let parent = SessionBlock(reason: "removed", from: "parent", pin: .init(kind: "session", id: "p"), message: "Gone.")
        XCTAssertEqual(ChatNoticeRules.blockedPlan(parent)?.clearLabel, "Clear that session's pin")
    }

    func testARoutinePinOpensTheRoutineAndOffersNoChange() throws {
        let blocked = SessionBlock(reason: "signed-out", account: AccountRef(id: "work", name: "Work"), from: "routine", pin: .init(kind: "routine", id: "r1"), message: "Its routine.")
        let plan = try XCTUnwrap(ChatNoticeRules.blockedPlan(blocked))
        XCTAssertEqual(plan.routine, "r1")
        XCTAssertNil(plan.change)
        XCTAssertNil(ChatNoticeRules.blockedPlan(nil))
    }

    func testHoldsGroupBySenderAndReasonAndTheNewestGroupsShow() {
        let list = [("a", "Plans", "bypass-default"), ("b", "Notes", "mode-mismatch"), ("c", "Plans", "bypass-default"), ("d", "Docs", "mode-unknown"), ("e", "Tests", "repo-setting")]
            .map { (id: $0.0, from: $0.1, why: $0.2) }
        let shown = ChatNoticeRules.groupHolds(list, shown: 3)
        XCTAssertEqual(shown.groups.map(\.from), ["Plans", "Docs", "Tests"])
        XCTAssertEqual(shown.groups.first?.ids, ["a", "c"])
        XCTAssertEqual(shown.hidden, 1)
    }

    func testTheHoldWordsFallBackForACauseOrAnOutcomeTheAppDoesNotKnow() {
        XCTAssertTrue(ChatNoticeRules.holdCause("bypass-default").hasPrefix("This chat is not prompting"))
        XCTAssertEqual(ChatNoticeRules.holdCause("new"), "The CLI gave a reason GhostShell does not know.")
        XCTAssertEqual(ChatNoticeRules.holdEnd("dropped"), "Let through by the CLI, then discarded (a rate limit, a repeat or a full queue).")
        XCTAssertEqual(ChatNoticeRules.holdEnd(""), "The CLI ended the hold without delivering.")
        XCTAssertEqual(ChatNoticeRules.holdLead(1, from: ""), "Message from another session")
        XCTAssertEqual(ChatNoticeRules.holdLead(3, from: "Plans"), "3 messages from Plans")
    }

    func testTheStreamCarriesTheUsageFlagTheEndedHoldAndTheBlockedPin() throws {
        XCTAssertEqual(ChatEvent(SSEEvent(name: "turn-end", data: #"{"error":true,"message":"Out.","usageOut":true}"#)), .turnEnd(error: true, message: "Out.", usageOut: true))
        XCTAssertEqual(ChatEvent(SSEEvent(name: "turn-end", data: #"{"error":true}"#)), .turnEnd(error: true, message: nil, usageOut: false))
        XCTAssertEqual(ChatEvent(SSEEvent(name: "hold-ended", data: #"{"id":"h","from":"Plans","state":"dropped","outcome":"expired"}"#)),
                       .holdEnded(id: "h", from: "Plans", state: "dropped", outcome: "expired"))
        let status = try JSONDecoder().decode(ChatStatus.self, from: Data(#"{"state":"idle","blocked":{"reason":"removed","from":"session","pin":{"kind":"session","id":"s"},"message":"Gone."}}"#.utf8))
        XCTAssertEqual(status.blocked?.pin, .init(kind: "session", id: "s"))
        XCTAssertEqual(status.blocked?.message, "Gone.")
    }

    func testTheNewestThreeAnswerableHoldsAreAskedAboutAndTheRestAreGrouped() throws {
        let json = #"[{"id":"a","holdId":"1","canDeliver":true},{"id":"b"},{"id":"c","holdId":"3","canDeliver":true},{"id":"d","holdId":"4","canDeliver":false},"#
            + #"{"id":"e","holdId":"5","canDeliver":true},{"id":"f","canDeliver":true},{"id":"g","holdId":"7","canDeliver":true}]"#
        let split = ChatNoticeRules.splitHolds(try JSONDecoder().decode([ChatHold].self, from: Data(json.utf8)))
        XCTAssertEqual(split.asked.map(\.id), ["c", "e", "g"])
        XCTAssertEqual(split.earlier, 1)
        XCTAssertEqual(split.rest.map(\.id), ["b", "d", "f"])
        XCTAssertEqual(ChatNoticeRules.holdEnd("denied"), "It was denied, so Claude did not see it.")
    }

    func testAReplacedHoldChangesTheCardsAndAPressRightAfterDoesNothing() throws {
        func holds(_ holdID: String) throws -> [ChatHold] { try JSONDecoder().decode([ChatHold].self, from: Data(#"[{"id":"h","holdId":"\#(holdID)"}]"#.utf8)) }
        XCTAssertNotEqual(ChatNoticeRules.heldCards(try holds("1"), ended: []), ChatNoticeRules.heldCards(try holds("2"), ended: []))
        XCTAssertNotEqual(ChatNoticeRules.heldCards(try holds("1"), ended: []), ChatNoticeRules.heldCards(try holds("1"), ended: ["x"]))
        let moved = ContinuousClock.now
        XCTAssertFalse(ChatNoticeRules.takesPress(movedAt: moved, at: moved.advanced(by: .milliseconds(499))))
        XCTAssertTrue(ChatNoticeRules.takesPress(movedAt: moved, at: moved.advanced(by: .milliseconds(500))))
        XCTAssertTrue(ChatNoticeRules.takesPress(movedAt: nil, at: moved))
        XCTAssertTrue(TerminalRules.hasHiddenCharacters("Run\u{200B} the tests"))
        XCTAssertFalse(TerminalRules.hasHiddenCharacters("Run the tests\nthen stop"))
    }

    func testNotSentNamesTheReason() {
        XCTAssertEqual(ChatNoticeRules.notSent("That message is too long for this session."), "Not sent: That message is too long for this session.")
    }

    // A chat whose row says Work while its process still runs on Personal. Mirrors the runningLine cases of test/account-pick-rules.test.mjs.
    private func pair(personalOut: Bool = false, workOut: Bool = false) throws -> [Account] {
        let out = #","out":{"text":"You've hit your limit","at":1}"#
        return try accounts(#"{"accounts":[{"id":"personal","name":"Personal"\#(personalOut ? out : "")},{"id":"work","name":"Work"\#(workOut ? out : "")}]}"#)
    }

    private func apart(_ patch: (inout ChatStatus) -> Void = { _ in }) -> ChatStatus {
        var status = ChatStatus(state: .idle, running: true)
        status.account = "personal"
        patch(&status)
        return status
    }

    func testTheWhyLineSaysWhenAChatMovesInEachStateItCanBeIn() throws {
        func line(_ patch: (inout ChatStatus) -> Void = { _ in }, _ accounts: [Account]? = nil, row: SessionRow? = nil) throws -> String {
            ChatNoticeRules.runningLine(row ?? SessionRow(id: "a", account: "work"), apart(patch), try accounts ?? pair())
        }
        XCTAssertEqual(try line { $0.state = .working }, "Still on Personal until this turn ends, then it moves to Work.")
        XCTAssertEqual(try line { $0.state = .waiting; $0.pending = [PendingApproval(requestID: "r", tool: "Bash")] }, "Still on Personal until you answer the request, then it moves to Work.")
        XCTAssertEqual(try line { $0.state = .working; $0.pending = [PendingApproval(requestID: "r", tool: "Send", queued: true)] }, "Still on Personal until this turn ends, then it moves to Work.", "a queued send is no card")
        XCTAssertEqual(try line { $0.jobs = 1 }, "Still on Personal until its background job ends, then it moves to Work.")
        XCTAssertEqual(try line { $0.jobs = 2 }, "Still on Personal until its background jobs end, then it moves to Work.")
        XCTAssertEqual(try line({ $0.jobs = 1 }, try pair(personalOut: true)), "Personal is out of usage. Your next message moves this session to Work and stops its background job.")
        XCTAssertEqual(try line({ $0.jobs = 3 }, try pair(personalOut: true)), "Personal is out of usage. Your next message moves this session to Work and stops its background jobs.")
        XCTAssertEqual(try line { _ in }, "Still on Personal. Your next message moves it to Work.")
        XCTAssertEqual(try line({ _ in }, try pair(personalOut: true)), "Still on Personal. Your next message moves it to Work.", "no job to stop")
        // Where nothing moves, only where the chat is is true.
        XCTAssertEqual(try line({ $0.jobs = 1 }, try pair(personalOut: true, workOut: true)), "Still on Personal.", "the wanted account is out too")
        XCTAssertEqual(try line({ $0.state = .working }, try pair(workOut: true)), "Still on Personal.")
        let blocked = try JSONDecoder().decode(SessionRow.self, from: Data(#"{"id":"a","account":"work","blocked":{"reason":"signed-out","from":"session","message":"Out."}}"#.utf8))
        XCTAssertEqual(try line({ $0.jobs = 1 }, row: blocked), "Still on Personal.", "the row is blocked")
        // Nothing to say when the two are the same, the chat is stopped or an account is not listed.
        XCTAssertEqual(try line { $0.account = "work" }, "")
        XCTAssertEqual(try line { $0.running = false }, "")
        XCTAssertEqual(try line({ _ in }, try accounts(#"{"accounts":[{"id":"work","name":"Work"}]}"#)), "")
        XCTAssertEqual(ChatNoticeRules.runningLine(nil, apart(), try pair()), "")
    }

    func testThePinAndOverflowLinesGiveWayWhileTheProcessIsOnAnotherAccount() throws {
        let spill = SessionRow(id: "a", account: "work", accountSpill: "personal")
        var there = apart()
        there.account = "work"
        XCTAssertEqual(ChatNoticeRules.spillLine(spill, try pair(), there), "Personal is out of usage, so this session runs on Work until Personal resets.")
        XCTAssertEqual(ChatNoticeRules.spillLine(spill, try pair(), apart()), "", "an overflow session whose process has not moved yet")
        let pinned = SessionRow(id: "a", account: "work", accountFrom: "session")
        XCTAssertTrue(ChatNoticeRules.pinnedStay(pinned, try pair(), there).hasPrefix("This session stays on Work"))
        XCTAssertEqual(ChatNoticeRules.pinnedStay(pinned, try pair(), apart()), "", "a session pin whose process has not moved yet")
    }

    func testTheProcessEventAndTheJobsCountAreReadAndAPartialOneBreaksNothing() throws {
        XCTAssertEqual(ChatEvent(SSEEvent(name: "process", data: #"{"running":true,"account":"personal","jobs":2}"#)), .process(running: true, account: "personal", jobs: 2))
        XCTAssertEqual(ChatEvent(SSEEvent(name: "process", data: #"{"running":true}"#)), .process(running: true, account: nil, jobs: 0))
        XCTAssertEqual(ChatEvent(SSEEvent(name: "process", data: #"{"jobs":1}"#)), .other(name: "process"))
        XCTAssertEqual(ChatEvent(SSEEvent(name: "process", data: "oops")), .other(name: "process"))
        var status = ChatStatus(state: .working)
        XCTAssertTrue(status.apply(.process(running: true, account: "personal", jobs: 1)))
        XCTAssertEqual([status.running, status.account == "personal", status.jobs == 1, status.state == .working], [true, true, true, true])
        status.apply(.exit)
        XCTAssertEqual(status.jobs, 0)
        XCTAssertEqual(try JSONDecoder().decode(ChatStatus.self, from: Data(#"{"state":"idle","jobs":3}"#.utf8)).jobs, 3)
        XCTAssertEqual(try JSONDecoder().decode(ChatStatus.self, from: Data(#"{"state":"idle"}"#.utf8)).jobs, 0)
        let queued = try JSONDecoder().decode(PendingApproval.self, from: Data(#"{"requestId":"r","tool":"Send","queued":true}"#.utf8))
        XCTAssertTrue(queued.queued)
    }
}
