import XCTest
@testable import GhostShellKit

private actor Script {
    var calls = 0
    var results: [Result<SessionIndex, GhostShellError>]
    init(_ results: [Result<SessionIndex, GhostShellError>]) { self.results = results }
    func next() throws -> SessionIndex {
        calls += 1
        let result = results.count > 1 ? results.removeFirst() : results[0]
        return try result.get()
    }
}

private actor Gate {
    var isOpen = false
    func open() { isOpen = true }
}

final class FeedTests: XCTestCase {
    private func index(_ ids: String...) -> SessionIndex { SessionIndex(started: ids.map { SessionRow(id: $0) }) }

    private func collect(_ feed: SessionIndexFeed, count: Int) async -> [FeedUpdate] {
        var seen: [FeedUpdate] = []
        for await update in feed.updates {
            seen.append(update)
            if seen.count == count { break }
        }
        return seen
    }

    func testEmitsOnChangeOnly() async {
        let script = Script([.success(index("a")), .success(index("a")), .success(index("a")), .success(index("a", "b"))])
        let feed = SessionIndexFeed(interval: .milliseconds(5)) { try await script.next() }
        await feed.resume()
        let seen = await collect(feed, count: 3)
        await feed.stop()
        XCTAssertEqual(seen, [.connection(.live), .index(index("a")), .index(index("a", "b"))])
    }

    func testReportsUnreachableThenLiveAgain() async {
        let script = Script([.failure(.unreachable), .success(index("a"))])
        let feed = SessionIndexFeed(interval: .milliseconds(5)) { try await script.next() }
        await feed.resume()
        let seen = await collect(feed, count: 4)
        await feed.stop()
        XCTAssertEqual(seen, [.loadFailed(GhostShellError.unreachable.localizedDescription), .connection(.unreachable), .connection(.live), .index(index("a"))])
    }

    func testSaysWhyTheFirstListDidNotLoadAndNothingOnceOneHas() async {
        let refused = GhostShellError.refused(status: 500, message: "The index is being rebuilt.")
        let script = Script([.failure(.server(status: 500)), .failure(refused), .failure(refused), .success(index("a")), .failure(.server(status: 502)), .success(index("b"))])
        let feed = SessionIndexFeed(interval: .milliseconds(5)) { try await script.next() }
        await feed.resume()
        let seen = await collect(feed, count: 8)
        await feed.stop()
        XCTAssertEqual(seen, [.loadFailed("HTTP 500"), .connection(.unreachable), .loadFailed("The index is being rebuilt."), .connection(.live), .index(index("a")),
                              .connection(.unreachable), .connection(.live), .index(index("b"))])
    }

    func testSignedOutEndsTheFeed() async {
        let script = Script([.failure(.signedOut)])
        let feed = SessionIndexFeed(interval: .milliseconds(5)) { try await script.next() }
        await feed.resume()
        let seen = await collect(feed, count: 5)
        XCTAssertEqual(seen, [])
    }

    func testPauseStopsLookingAndResumeLooksAtOnce() async throws {
        let script = Script([.success(index("a"))])
        let feed = SessionIndexFeed(interval: .milliseconds(5)) { try await script.next() }
        await feed.resume()
        try await Task.sleep(for: .milliseconds(60))
        await feed.pause()
        try await Task.sleep(for: .milliseconds(30))
        let paused = await script.calls
        try await Task.sleep(for: .milliseconds(60))
        let still = await script.calls
        XCTAssertGreaterThan(paused, 1)
        XCTAssertEqual(paused, still)
        await feed.resume()
        try await Task.sleep(for: .milliseconds(30))
        let later = await script.calls
        await feed.stop()
        XCTAssertGreaterThan(later, still)
    }

    func testAnOlderLookAnsweringLateDoesNotPutTheOldIndexBack() async throws {
        let order = Script([.success(index("old")), .success(index("new"))])
        let gate = Gate()
        let feed = SessionIndexFeed(interval: .seconds(60)) {
            let first = await order.calls == 0
            let found = try await order.next()
            // The first look answers only once the second has, so the order never rests on timing.
            for _ in 0..<5000 where first {
                if await gate.isOpen { break }
                try await Task.sleep(for: .milliseconds(1))
            }
            return found
        }
        let slow = Task { await feed.refresh() }
        for _ in 0..<5000 {
            if await order.calls > 0 { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        let started = await order.calls
        XCTAssertEqual(started, 1, "the first refresh never asked for the index")
        await feed.refresh()
        await gate.open()
        await slow.value
        let last = await feed.last
        XCTAssertEqual(last, index("new"), "the list refresh found is there before anyone reads updates")
        await feed.stop()
        let seen = await collect(feed, count: 2)
        XCTAssertEqual(seen, [.connection(.live), .index(index("new"))])
    }

    func testTheTimedLooksWaitWhileHeldAndARefreshStillLooks() async throws {
        let script = Script([.success(index("a"))])
        let feed = SessionIndexFeed(interval: .milliseconds(5)) { try await script.next() }
        await feed.hold { true }
        await feed.resume()
        try await Task.sleep(for: .milliseconds(60))
        let held = await script.calls
        await feed.refresh()
        let refreshed = await script.calls
        await feed.stop()
        XCTAssertEqual([held, refreshed], [0, 1])
    }

    func testARedrawReportsAnUnchangedListOnTheNextLookThatAnswers() async {
        let script = Script([.success(index("a")), .success(index("a")), .failure(.server(status: 500)), .success(index("a"))])
        let feed = SessionIndexFeed(interval: .seconds(60)) { try await script.next() }
        await feed.refresh()
        await feed.refresh()
        await feed.refresh(redraw: true)
        await feed.refresh()
        await feed.stop()
        let seen = await collect(feed, count: 5)
        XCTAssertEqual(seen, [.connection(.live), .index(index("a")), .connection(.unreachable), .connection(.live), .index(index("a"))])
    }
}
