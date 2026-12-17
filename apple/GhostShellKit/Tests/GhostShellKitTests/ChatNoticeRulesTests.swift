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

    func testNotSentNamesTheReason() {
        XCTAssertEqual(ChatNoticeRules.notSent("That message is too long for this session."), "Not sent: That message is too long for this session.")
    }
}
