import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

final class HeldTests: XCTestCase {
    private func held(_ json: String) throws -> HeldMessage { try JSONDecoder().decode(HeldMessage.self, from: Data(json.utf8)) }

    private func event(_ name: String, _ json: String) -> ChatEvent { ChatEvent(SSEEvent(name: name, data: json)) }

    func testTheStatusAndTheEventReadHeldMessages() throws {
        let body = #"{"state":"idle","held":[{"key":"k1","images":2,"why":"No room.","items":[{"kind":"user","text":"Hi"}]},{"key":"k2","items":[]}]}"#
        let status = try JSONDecoder().decode(ChatStatus.self, from: Data(body.utf8))
        XCTAssertEqual(status.held.map(\.key), ["k1", "k2"])
        XCTAssertEqual(status.held.first?.images, 2)
        XCTAssertEqual(status.held.first?.why, "No room.")
        XCTAssertEqual(status.held.last?.images, 0)
        XCTAssertNil(status.held.last?.why)
        XCTAssertEqual(try JSONDecoder().decode(ChatStatus.self, from: Data(#"{"state":"idle"}"#.utf8)).held, [], "an older server sends none")

        var now = ChatStatus()
        let added = try held(#"{"key":"k1","items":[{"kind":"user","text":"Hi"}]}"#)
        XCTAssertEqual(event("held", #"{"held":[{"key":"k1","items":[{"kind":"user","text":"Hi"}]}],"added":{"key":"k1","items":[{"kind":"user","text":"Hi"}]}}"#), .held([added], added: added))
        XCTAssertTrue(now.apply(event("held", #"{"held":[{"key":"k1","items":[]}]}"#)))
        XCTAssertEqual(now.held.map(\.key), ["k1"])
        now.apply(.exit)
        XCTAssertEqual(now.held.map(\.key), ["k1"], "a held message outlives the process")
    }

    func testTheNoteGoesUnderTheLastOfTheOwnersItems() throws {
        let message = try held(#"{"key":"k","items":[{"kind":"user","text":"One"},{"kind":"user","text":"Two"}]}"#)
        XCTAssertEqual(HeldRules.rows([message]), [
            .bubble(key: "held-k-0", message: UserMessage(text: "One", files: [], images: []), note: nil),
            .bubble(key: "held-k-1", message: UserMessage(text: "Two", files: [], images: []), note: "Sends once GhostShell has restarted."),
        ])
    }

    func testTheNoteSaysWhyItWasNotSentAndCountsPictures() throws {
        func note(_ extra: String) throws -> String? {
            guard case .bubble(_, _, let note)? = HeldRules.rows([try held("{\"key\":\"k\",\(extra),\"items\":[{\"kind\":\"user\",\"text\":\"Hi\"}]}")]).first else { return nil }
            return note
        }
        XCTAssertEqual(try note(#""images":1"#), "With 1 picture. Sends once GhostShell has restarted.")
        XCTAssertEqual(try note(#""images":3,"why":"The session is busy.""#), "With 3 pictures. Not sent yet: The session is busy. GhostShell tries again every minute.")
        XCTAssertEqual(try note(#""why":"""#), "Sends once GhostShell has restarted.")
    }

    func testAMessageWithNothingOfTheOwnersGetsTheNoteOnALineOfItsOwn() throws {
        let rows = HeldRules.rows([try held(#"{"key":"k","items":[{"kind":"bash","command":"ls"}]}"#)])
        XCTAssertEqual(rows.map(\.id), ["held-k-0", "held-k-note"])
        XCTAssertEqual(rows.last, .note(key: "held-k-note", text: "Sends once GhostShell has restarted."))
    }

    func testASendReplySaysItWasQueued() throws {
        func reply(_ json: String) throws -> SendReply { try JSONDecoder().decode(SendReply.self, from: Data(json.utf8)) }
        XCTAssertTrue(try reply(#"{"state":"idle","queued":true}"#).queued)
        XCTAssertFalse(try reply(#"{"state":"idle"}"#).queued)
    }

    @MainActor
    func testAHeldEventDropsTheEchoOfTheSendThatMadeIt() {
        let store = MemoryTokenStore()
        let chat = ChatContext(sessionID: "held-echo", client: GhostShellClient(address: ServerAddress("https://ghost.example.com")!, store: store))
        let model = ChatModel(chat: chat)
        chat.beginSending(SendingMessage(text: "Hi"))
        chat.beginSending(SendingMessage(text: "Other"))
        model.handle(event("held", #"{"held":[{"key":"k","items":[{"kind":"user","text":"Hi"}]}],"added":{"key":"k","items":[{"kind":"user","text":"Hi"}]}}"#))
        XCTAssertEqual(chat.sending.map(\.text), ["Other"])
        XCTAssertEqual(chat.status?.held.map(\.key), ["k"])
    }
}
