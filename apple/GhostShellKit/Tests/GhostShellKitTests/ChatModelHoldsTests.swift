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

    func testOnlyTheNewestHundredAreKept() {
        let first = visit("holds-cap")
        for n in 0..<105 { first.handle(.holdEnded(id: "h\(n)", from: "me", state: "dropped", outcome: "x")) }
        let kept = visit("holds-cap").endedHolds
        XCTAssertEqual(kept.count, 100)
        XCTAssertEqual(kept.first?.id, "h5")
    }
}
