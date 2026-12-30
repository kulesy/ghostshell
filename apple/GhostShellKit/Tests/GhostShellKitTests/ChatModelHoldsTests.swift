import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class ChatModelHoldsTests: XCTestCase {
    private static let address = ServerAddress("https://ghost.example.com")!

    /// A new model for the session, as opening the chat again builds one. No request is made, so the client needs no server.
    private func visit(_ session: String) -> ChatModel {
        ChatModel(chat: ChatContext(sessionID: session, client: GhostShellClient(address: Self.address, store: MemoryTokenStore())))
    }

    func testDroppedHoldsSurviveLeavingAndReopeningTheChat() {
        let first = visit("holds-survive")
        first.handle(.holdEnded(id: "a", from: "me", state: "dropped", outcome: "Not delivered"))
        first.handle(.holdEnded(id: "b", from: "me", state: "sent", outcome: ""))
        XCTAssertEqual(visit("holds-survive").endedHolds.map(\.id), ["a"])
        XCTAssertEqual(visit("holds-other").endedHolds, [])
    }

    func testDismissedHoldsStayGoneOnReopening() {
        let first = visit("holds-dismiss")
        first.handle(.holdEnded(id: "a", from: "me", state: "dropped", outcome: "x"))
        first.handle(.holdEnded(id: "b", from: "me", state: "dropped", outcome: "y"))
        first.dismissHolds(["a"])
        XCTAssertEqual(visit("holds-dismiss").endedHolds.map(\.id), ["b"])
    }

    private func answered(_ session: String, status: Int, _ body: String) async -> (ChatModel, String?) {
        ComposerStub.reset { _ in (status, body) }
        let model = ChatModel(chat: ChatContext(sessionID: session, client: await composerStubClient()))
        return (model, await model.decideHold("h4", holdID: "hold-4", .deliver))
    }

    func testAHoldThatHasGoneSaysSoInTheChatAndAnyOtherRefusalStaysOnItsCard() async {
        let (gone, why) = await answered("holds-gone", status: 410, #"{"error":"That message is no longer held."}"#)
        XCTAssertEqual(why, "That message is no longer held.")
        XCTAssertEqual(gone.notice, "That message is no longer held.")
        let changedWords = "That message changed. Read it again before you allow it."
        let (changed, said) = await answered("holds-changed", status: 410, #"{"error":"That message changed. Read it again before you allow it.","changed":true}"#)
        XCTAssertEqual(said, changedWords)
        XCTAssertEqual(changed.notice, "", "its card stays and says it")
        let (refused, words) = await answered("holds-refused", status: 409, #"{"error":"That session is not running here."}"#)
        XCTAssertEqual(words, "That session is not running here.")
        XCTAssertEqual(refused.notice, "")
        XCTAssertEqual(ComposerStub.count(), 1, "a refusal is not sent again")
        let (_, sent) = await answered("holds-sent", status: 200, "{}")
        XCTAssertNil(sent)
    }

    func testOnlyTheNewestHundredAreKept() {
        let first = visit("holds-cap")
        for n in 0..<105 { first.handle(.holdEnded(id: "h\(n)", from: "me", state: "dropped", outcome: "x")) }
        let kept = visit("holds-cap").endedHolds
        XCTAssertEqual(kept.count, 100)
        XCTAssertEqual(kept.first?.id, "h5")
    }
}
