import XCTest
@testable import GhostShellKit

/// The feed tests of test/widget-data.test.mjs, with timers run by hand.
@MainActor
final class WidgetFeedTests: XCTestCase {
    private struct Offline: LocalizedError { var errorDescription: String? { "offline" } }

    /// The timers a feed has set and not cancelled.
    @MainActor
    private final class Timers {
        private(set) var waiting: [Int: (every: Duration, then: @MainActor () -> Void)] = [:]
        private var made = 0

        var wait: WidgetFeed.Wait {
            { every, then in
                self.made += 1
                let id = self.made
                self.waiting[id] = (every, then)
                return { self.waiting[id] = nil }
            }
        }

        func tick() {
            guard let first = waiting.keys.min(), let timer = waiting.removeValue(forKey: first) else { return XCTFail("no timer") }
            timer.then()
        }
    }

    /// An ask that stays out until the test answers it.
    @MainActor
    private final class Held {
        private(set) var asks = 0
        private var out: CheckedContinuation<String, Never>?

        func ask() async -> String {
            asks += 1
            return await withCheckedContinuation { out = $0 }
        }

        func answer(_ reply: String) {
            out?.resume(returning: reply)
            out = nil
        }
    }

    private func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    func testTheIntervalIsSixtySecondsUnlessAskedAndStaysBetweenThirtyAndAnHour() {
        let cases: [(JSONValue, Int)] = [(.null, 60), (.number(1), 30), (.number(-5), 30), (.number(30), 30), (.number(45.4), 45),
                                         (.number(3600), 3600), (.number(999_999), 3600), (.string("90"), 60), (.number(.infinity), 60)]
        for (asked, seconds) in cases {
            XCTAssertEqual(WidgetFeed.everySeconds(.object(["every_seconds": asked])), seconds, "\(asked)")
        }
        XCTAssertEqual(WidgetFeed.everySeconds(.object(["query": .string("github_status")])), 60)
    }

    func testItAsksAtOnceAndOnTheIntervalPausesWhileHiddenAndStopsWhenTold() async {
        let timers = Timers()
        var sent: [String] = []
        var asks = 0
        let feed = WidgetFeed(every: .seconds(30), shown: true, ask: {
            asks += 1
            if asks == 2 { throw Offline() }
            return #"{"data":\#(asks),"at":1}"#
        }, send: { sent.append($0) }, wait: timers.wait)
        await settle()
        XCTAssertEqual(sent, [#"{"data":1,"at":1}"#])
        XCTAssertEqual(timers.waiting.values.map(\.every), [.seconds(30)])
        timers.tick()
        await settle()
        XCTAssertEqual(sent.last, #"{"error":"offline"}"#)
        XCTAssertEqual(timers.waiting.values.map(\.every), [.seconds(10)], "a failure is asked again soon")
        feed.setShown(false)
        XCTAssertEqual(timers.waiting.count, 0)
        feed.setShown(true)
        await settle()
        XCTAssertEqual(asks, 3)
        XCTAssertEqual(timers.waiting.count, 1)
        feed.setShown(true)
        await settle()
        XCTAssertEqual(asks, 3, "only a change asks again")
        feed.stop()
        XCTAssertEqual(timers.waiting.count, 0)
        feed.setShown(false)
        feed.setShown(true)
        await settle()
        XCTAssertEqual(asks, 3)
    }

    func testItAsksAgainSoonWhileAnAnswerIsSettlingThenGoesBackToTheInterval() async {
        let timers = Timers()
        var asks = 0
        let feed = WidgetFeed(every: .seconds(3600), shown: true, ask: {
            asks += 1
            return asks == 1 ? #"{"data":[],"at":1,"settling":true}"# : #"{"data":[],"at":2}"#
        }, send: { _ in }, wait: timers.wait)
        await settle()
        XCTAssertEqual(timers.waiting.values.map(\.every), [.seconds(10)])
        timers.tick()
        await settle()
        XCTAssertEqual(timers.waiting.values.map(\.every), [.seconds(3600)])
        feed.stop()
    }

    func testAFeedThatStartsHiddenAsksWhenItShowsAndAnAnswerAfterTheStopGoesNowhere() async {
        let timers = Timers()
        let held = Held()
        var sent: [String] = []
        let feed = WidgetFeed(every: .seconds(1), shown: false, ask: { await held.ask() }, send: { sent.append($0) }, wait: timers.wait)
        await settle()
        XCTAssertEqual(held.asks, 0)
        feed.setShown(true)
        feed.setShown(false)
        feed.setShown(true)
        await settle()
        XCTAssertEqual(held.asks, 1, "one ask is out at a time")
        feed.stop()
        held.answer(#"{"data":1}"#)
        await settle()
        XCTAssertEqual(sent, [])
        XCTAssertEqual(timers.waiting.count, 0)
    }

    func testAnAnswerThatArrivesWhileHiddenIsSentAndSetsNoTimer() async {
        let timers = Timers()
        let held = Held()
        var sent: [String] = []
        let feed = WidgetFeed(every: .seconds(30), shown: true, ask: { await held.ask() }, send: { sent.append($0) }, wait: timers.wait)
        await settle()
        feed.setShown(false)
        held.answer(#"{"data":1}"#)
        await settle()
        XCTAssertEqual(sent, [#"{"data":1}"#])
        XCTAssertEqual(timers.waiting.count, 0)
    }
}
