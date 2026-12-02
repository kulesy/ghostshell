import XCTest
@testable import GhostShellKit

/// The rules behind the message box's paste, `!` mode, typing ping and MCP list, each mirroring the page's own rules file.
final class ComposerActionsTests: XCTestCase {
    func testAPasteOfFilesAttachesUnlessItHoldsSeveralLinesOrATab() {
        XCTAssertTrue(PasteRules.attaches(files: 1, text: ""))
        XCTAssertTrue(PasteRules.attaches(files: 2, text: "photo.png"))
        XCTAssertFalse(PasteRules.attaches(files: 1, text: "a\tb"))
        XCTAssertFalse(PasteRules.attaches(files: 1, text: "a\r\nb"))
        XCTAssertFalse(PasteRules.attaches(files: 0, text: ""))
    }

    func testBangModeNeedsATerminalAndASessionBox() {
        XCTAssertEqual(TerminalRules.bangMode(text: "!ls -la ", terminal: true, draft: false), "ls -la")
        XCTAssertEqual(TerminalRules.bangMode(text: "!", terminal: true, draft: false), "")
        XCTAssertNil(TerminalRules.bangMode(text: "!ls", terminal: false, draft: false))
        XCTAssertNil(TerminalRules.bangMode(text: "!ls", terminal: true, draft: true))
        XCTAssertNil(TerminalRules.bangMode(text: " !ls", terminal: true, draft: false))
        XCTAssertEqual(TerminalRules.leaveBang("!  ls"), "ls")
        XCTAssertEqual(TerminalRules.leaveBang("ls"), "ls")
    }

    func testTheTypingPingIsOfferedOnlyInAGroupsOwnChat() {
        var index = SessionIndex()
        index.groups = [SessionGroup(id: "g", name: "G", session: SessionRow(id: "chat", title: "Chat", state: .idle))]
        XCTAssertFalse(GroupRules.typingOffered(index, sessionID: "chat"), "an older server has no group updates")
        index.features = SessionFeatures(groupUpdates: true)
        XCTAssertTrue(GroupRules.typingOffered(index, sessionID: "chat"))
        XCTAssertFalse(GroupRules.typingOffered(index, sessionID: "other"))
        XCTAssertFalse(GroupRules.typingOffered(nil, sessionID: "chat"))
    }

    func testThePingWaitsTenSecondsBetweenSends() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(GroupRules.pingDue(last: nil, now: now))
        XCTAssertFalse(GroupRules.pingDue(last: now.addingTimeInterval(-9.9), now: now))
        XCTAssertTrue(GroupRules.pingDue(last: now.addingTimeInterval(-10), now: now))
    }

    func testMcpServersReadInWordsAndAnUnknownStatusStaysIdle() {
        let rows = mcpRows([McpServer(name: "docs", status: "connected", reloadable: true), McpServer(name: "db", status: "needs-auth", error: ""),
                            McpServer(name: "x", status: "failed", error: "Boom"), McpServer(name: "y", status: "half-open")])
        XCTAssertEqual(rows.map(\.state), ["Connected", "Needs sign-in", "Failed", "Half open"])
        XCTAssertEqual(rows.map(\.tone), [.ok, .wait, .problem, .idle])
        XCTAssertEqual(rows.map(\.reloadable), [true, false, false, false])
        XCTAssertEqual(rows.map(\.error), [nil, nil, "Boom", nil])
    }

    func testAnMcpSectionShowsForAChatThatIsNotRunningOrHasServers() {
        XCTAssertFalse(hasMcp(nil))
        XCTAssertTrue(hasMcp(McpList(running: false)))
        XCTAssertFalse(hasMcp(McpList(running: true)))
        XCTAssertTrue(hasMcp(McpList(running: true, servers: [McpServer(name: "a", status: "connected")])))
    }

    func testAnMcpReplyNeedsRunningAndSkipsAServerItCannotRead() throws {
        let list = try JSONDecoder().decode(McpList.self, from: Data(#"{"running":true,"servers":[{"name":"a","status":"connected","reloadable":true},{"status":"x"}]}"#.utf8))
        XCTAssertEqual(list.servers.map(\.name), ["a"])
        XCTAssertThrowsError(try JSONDecoder().decode(McpList.self, from: Data(#"{"servers":[]}"#.utf8)))
    }
}
