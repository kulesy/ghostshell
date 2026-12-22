import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class ComposerModelsTests: XCTestCase {
    private let address = ServerAddress("https://ghost.example.com/app")!

    private func makeModel(id: String) async -> ComposerModel {
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self])
        let chat = ChatContext(sessionID: id, client: client, session: ChatSessionInfo(id: id, cwd: "/h/x"))
        return ComposerModel.of(chat, refreshIndex: {})
    }

    /// Waits until the load's request is out. The stub answers after a pause, so the test acts before the load can finish.
    private func waitForRequest() async throws {
        for _ in 0..<500 {
            if TerminalStub.requests().contains(where: { $0.request.url?.path.hasSuffix("/api/models") == true }) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("No models request went out")
    }

    private func slowFailure() { TerminalStub.reset { _ in Thread.sleep(forTimeInterval: 0.6); return (500, #"{"error":"The CLI did not answer."}"#) } }

    func testAnOlderLoadThatFailsAfterTheListArrivedLeavesNoError() async throws {
        slowFailure()
        let model = await makeModel(id: "models-a")
        let older = Task { await model.loadModels() }
        try await waitForRequest()
        ComposerStore.shared.store(models: [ListedModel(id: "claude-opus-5-5", label: "Opus 5.5")], for: "id:models-a")
        await older.value
        XCTAssertEqual(model.listedModels?.count, 1)
        XCTAssertNil(model.modelsError)
    }

    func testALoadThatFailsLeavesItsErrorUntilTheNextLoadSucceeds() async {
        TerminalStub.reset { _ in (500, #"{"error":"The CLI did not answer."}"#) }
        let model = await makeModel(id: "models-b")
        await model.loadModels()
        XCTAssertNotNil(model.modelsError)
        TerminalStub.reset { _ in (200, #"{"models":[{"id":"claude-opus-5-5","label":"Opus 5.5"}]}"#) }
        await model.loadModels()
        XCTAssertNil(model.modelsError)
        XCTAssertEqual(model.listedModels?.count, 1)
    }

    func testAnErrorShowsWhileAnotherChatsListFillsTheNames() async {
        TerminalStub.reset { _ in (500, #"{"error":"The CLI did not answer."}"#) }
        ComposerStore.shared.store(models: [ListedModel(id: "claude-opus-5-5", label: "Opus 5.5")], for: "id:models-other")
        let model = await makeModel(id: "models-e")
        await model.loadModels()
        XCTAssertNotNil(model.listedModels)
        XCTAssertNotNil(model.modelsError)
    }

    func testTheLastErrorStaysWhileTheNextLoadRuns() async throws {
        slowFailure()
        let model = await makeModel(id: "models-d")
        await model.loadModels()
        let error = try XCTUnwrap(model.modelsError)
        slowFailure()
        let retry = Task { await model.loadModels() }
        try await waitForRequest()
        XCTAssertEqual(model.modelsError, error)
        await retry.value
    }

    func testACancelledLoadSaysNothing() async throws {
        slowFailure()
        let model = await makeModel(id: "models-c")
        let dropped = Task { await model.loadModels() }
        try await waitForRequest()
        dropped.cancel()
        await dropped.value
        XCTAssertNil(model.modelsError)
    }
}
