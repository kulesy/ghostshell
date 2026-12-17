import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// Mirrors endedByChat and ENDED_KEPT in public/ui/session.js: undelivered holds outlive the chat's pane and wait for a Dismiss.
final class EndedHoldsTests: XCTestCase {
    private static let address = ServerAddress("https://ghost.example.com")!

    @MainActor
    private func model(_ id: String) async -> ChatModel {
        let store = MemoryTokenStore()
        await store.save(String(repeating: "ab12", count: 16), for: Self.address)
        return ChatModel(chat: ChatContext(sessionID: id, client: GhostShellClient(address: Self.address, store: store)))
    }

    @MainActor
    func testAnUndeliveredHoldWaitsForTheChatToOpenAgain() async {
        let first = await model("held-a")
        first.handle(.holdEnded(id: "h1", from: "Build agent", state: "dropped", outcome: "dropped"))
        first.handle(.holdEnded(id: "h2", from: "Build agent", state: "delivered", outcome: ""))
        first.close()
        let again = await model("held-a")
        XCTAssertEqual(again.endedHolds.map(\.id), ["h1"], "Only the dropped hold comes back")
        let other = await model("held-b")
        XCTAssertTrue(other.endedHolds.isEmpty, "Each chat keeps its own")
    }

    @MainActor
    func testDismissRemovesTheHoldForGood() async {
        let first = await model("held-c")
        first.handle(.holdEnded(id: "h1", from: "Build agent", state: "dropped", outcome: "dropped"))
        first.handle(.holdEnded(id: "h2", from: "Build agent", state: "dropped", outcome: "dropped"))
        first.dismissHolds(["h1"])
        let again = await model("held-c")
        XCTAssertEqual(again.endedHolds.map(\.id), ["h2"])
    }

    @MainActor
    func testOnlyTheLastHundredAreKept() async {
        let first = await model("held-d")
        for n in 0..<105 { first.handle(.holdEnded(id: "h\(n)", from: "Build agent", state: "dropped", outcome: "dropped")) }
        let again = await model("held-d")
        XCTAssertEqual(again.endedHolds.count, 100)
        XCTAssertEqual(again.endedHolds.first?.id, "h5")
    }
}
