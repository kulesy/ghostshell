import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// Answers each path from a table, so a test can fail one list and not the others. The token in these tests is fake.
private final class ListStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var answers: [String: (Int, String)] = [:]
    private static let lock = NSLock()

    static func answer(_ path: String, _ status: Int, _ body: String) { lock.lock(); answers[path] = (status, body); lock.unlock() }
    static func reply(_ path: String) -> (Int, String) { lock.lock(); defer { lock.unlock() }; return answers[path] ?? (404, "{}") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.reply(request.url?.path ?? "")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class RoutinesStoreTests: XCTestCase {
    private func makeStore() async -> RoutinesStore {
        let address = ServerAddress("https://ghost.example.com")!
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        ListStub.answer("/api/sessions", 200, #"{"features":{"scheduled":true}}"#)
        ListStub.answer("/api/routines", 200, #"{"routines":[]}"#)
        let store = RoutinesStore()
        store.start(GhostShellClient(address: address, store: tokens, protocols: [ListStub.self]), polling: false)
        return store
    }

    // The page shows "Could not load scheduled sessions" for a failed first load, and keeps the list it has after a later failure.
    func testAFailedScheduledLoadIsKeptAndTheListSurvivesAnotherFailure() async {
        let store = await makeStore()
        ListStub.answer("/api/scheduled", 500, "{}")
        await store.refresh()
        XCTAssertNil(store.scheduled)
        XCTAssertEqual(store.scheduledFailure, GhostShellError.server(status: 500).errorDescription)
        XCTAssertNil(store.failure, "the routines loaded")

        ListStub.answer("/api/scheduled", 200, #"{"scheduled":[{"id":"a","title":"A"}]}"#)
        await store.refresh()
        XCTAssertEqual(store.scheduled?.map(\.id), ["a"])
        XCTAssertNil(store.scheduledFailure)

        ListStub.answer("/api/scheduled", 500, "{}")
        await store.refresh()
        XCTAssertEqual(store.scheduled?.map(\.id), ["a"])
        XCTAssertNotNil(store.scheduledFailure)
    }

    func testAFailedFeaturesCallIsTheScheduledFailureUntilItAnswers() async {
        let store = await makeStore()
        ListStub.answer("/api/sessions", 500, "{}")
        ListStub.answer("/api/routines", 500, "{}")
        await store.refresh()
        XCTAssertNil(store.scheduled)
        XCTAssertEqual(store.scheduledFailure, GhostShellError.server(status: 500).errorDescription)

        ListStub.answer("/api/sessions", 200, #"{"features":{}}"#)
        await store.refresh()
        XCTAssertNil(store.scheduledFailure)
        XCTAssertTrue(store.featuresLoaded)
    }

    // The page toasts every routine write in its one region, and a started run's Open goes to the session.
    func testANoteGoesToTheToastAndOpenGoesToTheSession() async {
        let store = await makeStore()
        let toasts = ToastCenter()
        let opened = Opened()
        store.toasts = toasts
        store.openSession = { opened.id = $0 }

        store.say("Started \u{201C}Nightly\u{201D}.", open: "run-1")
        XCTAssertEqual(toasts.note?.text, "Started \u{201C}Nightly\u{201D}.")
        XCTAssertEqual(toasts.note?.action?.label, "Open")
        toasts.note?.action?.run()
        XCTAssertEqual(opened.id, "run-1")

        store.say("Nope", problem: true)
        XCTAssertEqual(toasts.note?.problem, true)
        XCTAssertNil(toasts.note?.action)
    }
}

@MainActor private final class Opened {
    var id: String?
}
