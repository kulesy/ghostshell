import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

private func ran(_ command: String) -> String {
    #"{"id":"r1","command":"\#(command)","cwd":"/h/x","source":"bang","startedAt":1000,"endedAt":null,"exitCode":null,"signal":null,"stopped":false,"running":true,"truncated":false,"delivered":null,"output":[]}"#
}

@MainActor
final class ComposerBangTests: XCTestCase {
    private let address = ServerAddress("https://ghost.example.com/app")!

    private func makeModel(id: String, terminal: Bool = true) async -> (ComposerModel, ChatContext) {
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self])
        let chat = ChatContext(sessionID: id, client: client, session: ChatSessionInfo(id: id, cwd: "/h/x"))
        chat.terminalAvailable = terminal
        return (ComposerModel.of(chat, refreshIndex: {}), chat)
    }

    private func runs() -> [(request: URLRequest, body: Data)] { TerminalStub.requests().filter { $0.request.url?.path.hasSuffix("/terminal/run") == true } }

    func testATextStartingWithABangIsCommandModeOnlyWithATerminal() async {
        let (model, _) = await makeModel(id: "bang-a")
        XCTAssertTrue(model.offersBang)
        model.text = "!ls"
        XCTAssertNotNil(model.bang)
        XCTAssertTrue(model.canSend)
        model.text = "!  "
        XCTAssertNotNil(model.bang)
        XCTAssertFalse(model.canSend)
        let (plain, _) = await makeModel(id: "bang-b", terminal: false)
        plain.text = "!ls"
        XCTAssertNil(plain.bang)
        XCTAssertFalse(plain.offersBang)
    }

    func testANewSessionIsNeverInCommandMode() {
        let model = ComposerModel.newSession(client: GhostShellClient(address: address, store: MemoryTokenStore()), group: nil, refreshIndex: {}, started: { _ in })
        model.text = "!ls"
        XCTAssertNil(model.bang)
    }

    func testTheHintNamesTheSessionFolder() async {
        let (model, chat) = await makeModel(id: "bang-c")
        XCTAssertEqual(model.bangHint, "Runs in /h/x. Claude sees the result.")
        chat.session.cwd = ""
        XCTAssertEqual(model.bangHint, "Runs in the session folder. Claude sees the result.")
    }

    func testEscapeLeavesCommandModeAndKeepsTheCommand() async {
        let (model, _) = await makeModel(id: "bang-d")
        model.text = "!  ls -la"
        XCTAssertTrue(model.escape())
        XCTAssertEqual(model.text, "ls -la")
        XCTAssertNil(model.bang)
    }

    func testEnterRunsTheCommandAsABangRunAndClearsTheBox() async throws {
        TerminalStub.reset { request in request.url?.path.hasSuffix("/terminal/run") == true ? (200, #"{"run":\#(ran("ls"))}"#) : (200, "{}") }
        let (model, chat) = await makeModel(id: "bang-e")
        let before = chat.scrollRequests
        model.text = "!ls"
        await model.send()
        XCTAssertEqual(model.text, "")
        XCTAssertEqual(model.notice, "")
        XCTAssertGreaterThan(chat.scrollRequests, before)
        let sent = try XCTUnwrap(runs().first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        XCTAssertEqual(body["command"] as? String, "ls")
        XCTAssertEqual(body["source"] as? String, "bang")
        XCTAssertFalse(TerminalStub.requests().contains { $0.request.url?.path.hasSuffix("/message") == true })
    }

    func testARefusedCommandPutsTheTextBackAndSaysWhy() async {
        TerminalStub.reset { request in request.url?.path.hasSuffix("/terminal/run") == true ? (409, #"{"error":"Too many commands are running."}"#) : (200, "{}") }
        let (model, _) = await makeModel(id: "bang-f")
        model.text = "!sleep 9"
        await model.send()
        XCTAssertEqual(model.text, "!sleep 9")
        XCTAssertFalse(model.notice.isEmpty)
    }
}
