import XCTest
@testable import GhostShellKit

// Mirrors the bash item tests in test/terminal-rules.test.mjs.
final class TerminalBangsTests: XCTestCase {
    private func run(_ id: String, _ command: String = "ls", source: String = "bang", at: Double = 1000) -> TerminalRun {
        try! JSONDecoder().decode(TerminalRun.self, from: Data(#"{"id":"\#(id)","command":"\#(command)","cwd":"/h/x","source":"\#(source)","startedAt":\#(at),"running":false}"#.utf8))
    }

    private func bash(_ command: String, at: Double? = nil) -> ChatItem {
        ChatItem(key: "i", at: at.map { Date(timeIntervalSince1970: $0 / 1000) }, body: .bash(BashRun(command: command, stdout: "", stderr: "")))
    }

    private func said(at: Double? = nil) -> ChatItem {
        ChatItem(key: "m", at: at.map { Date(timeIntervalSince1970: $0 / 1000) }, body: .assistant(msgID: "m", text: "hi"))
    }

    func testABashItemTakesTheEarliestRunWithItsCommandThatStartedBeforeItOnce() {
        let runs = [run("a", at: 1000), run("b", at: 5000), run("c", source: "panel", at: 1000)]
        XCTAssertEqual(TerminalRules.landedRuns(runs, items: [bash("ls", at: 6000)]), ["a"])
        XCTAssertEqual(TerminalRules.landedRuns(runs, items: [bash("ls", at: 6000), bash("ls", at: 7000)]), ["a", "b"])
        XCTAssertEqual(TerminalRules.landedRuns(runs, items: [bash("ls", at: 3000)]), ["a"], "an item written before the second run began is not for it")
        XCTAssertEqual(TerminalRules.landedRuns(runs, items: [bash("pwd", at: 6000)]), [])
        XCTAssertEqual(TerminalRules.landedRuns(runs, items: [bash("  ls\n", at: 6000)]), ["a"], "a command is compared without the space round it")
        XCTAssertEqual(TerminalRules.landedRuns(runs, items: [bash("ls", at: -10_000)]), [], "an item that came before any run began is for none")
    }

    func testABashItemWithNoTimeStillTakesARunByItsCommand() {
        XCTAssertEqual(TerminalRules.landedRuns([run("a", at: 9e12)], items: [bash("ls")]), ["a"])
    }

    func testTheRunsShownAfterTheTranscriptAreTheBangRunsItDoesNotHoldYet() {
        let runs = [run("a", "ls", at: 1000), run("b", "pwd", at: 2000), run("c", "ls", source: "block")]
        XCTAssertEqual(TerminalRules.pendingBangs(runs: runs, items: [bash("ls", at: 3000)], hasEarlier: false).map(\.key), ["b"])
        XCTAssertEqual(TerminalRules.pendingBangs(runs: runs, items: [], hasEarlier: false).map(\.key), ["a", "b"])
    }

    func testARunAHeldMessageShowsIsNotDrawnTwice() throws {
        let held = try JSONDecoder().decode(HeldMessage.self, from: Data(#"{"key":"k","items":[{"kind":"bash","command":"ls"}]}"#.utf8))
        let runs = [run("a", "ls", at: 1000), run("b", "pwd", at: 2000)]
        XCTAssertEqual(TerminalRules.pendingBangs(runs: runs, items: [], held: [held], hasEarlier: false).map(\.key), ["b"])
    }

    func testWithEarlierMessagesNotLoadedARunBeforeTheOldestItemOnShowIsLeftOut() {
        let runs = [run("old", at: 1000), run("new", "pwd", at: 9000)]
        XCTAssertEqual(TerminalRules.pendingBangs(runs: runs, items: [said(at: 5000)], hasEarlier: true).map(\.key), ["new"])
        XCTAssertEqual(TerminalRules.pendingBangs(runs: runs, items: [said(at: 5000)], hasEarlier: false).map(\.key), ["old", "new"])
        XCTAssertEqual(TerminalRules.pendingBangs(runs: runs, items: [said()], hasEarlier: true).map(\.key), ["old", "new"], "with no time to compare, none is left out")
    }

    func testTheRunABashItemCameFromIsTheLatestBangRunWithItsCommandThatBeganBeforeIt() {
        let runs = [run("a", at: 1000), run("b", at: 5000), run("c", source: "panel", at: 6000)]
        XCTAssertEqual(TerminalRules.runOfItem(runs, command: "ls", at: Date(timeIntervalSince1970: 6)).map(\.key), "b")
        XCTAssertEqual(TerminalRules.runOfItem(runs, command: "ls", at: Date(timeIntervalSince1970: 2.5)).map(\.key), "a")
        XCTAssertNil(TerminalRules.runOfItem(runs, command: "ls", at: Date(timeIntervalSince1970: -10)))
        XCTAssertNil(TerminalRules.runOfItem(runs, command: "pwd", at: Date(timeIntervalSince1970: 6)))
    }
}
