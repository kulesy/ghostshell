#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
@Observable
private final class Under { var height: CGFloat = 0 }

private struct Harness: View {
    let model: ChatModel
    let under: Under
    var body: some View {
        VStack(spacing: 0) {
            ChatThreadView()
            Color.clear.frame(height: under.height)
        }
        .environment(model)
    }
}

/// The chat thread in a window that is never shown. "Scroll to end" is on screen exactly when the thread has let go of the end.
@MainActor
final class ChatThreadScrollTests: XCTestCase {
    private let address = ServerAddress("https://ghost.example.com/app")!
    private let first = NSSize(width: 960, height: 640)
    private let smaller = NSSize(width: 640, height: 472)

    private final class Feed: @unchecked Sendable { var arrived = false }

    private struct Rig {
        let window: NSWindow
        let model: ChatModel
        let under: Under
        let feed: Feed
        /// Looked up each time, as a jump to the end opens the thread again.
        @MainActor var scroll: NSScrollView { ChatThreadScrollTests.findScroll(window.contentView!)! }
    }

    /// Rows of 1 to 9 sentences, so the lazy stack's estimate is wrong by a different amount for each width.
    private func items(_ range: Range<Int>) -> String {
        range.map { n in
            n % 2 == 0
                ? #"{"kind":"user","text":"question \#(n) about the build and how it runs"}"#
                : #"{"kind":"assistant","msgId":"m\#(n)","text":"Answer \#(n). \#(String(repeating: "The build compiles each module and reports the result. ", count: 1 + (n * 7 + 1) % 9))"}"#
        }.joined(separator: ",")
    }

    private func settle(_ r: Rig, _ ticks: Int = 12) async throws {
        for _ in 0..<ticks { r.window.layoutIfNeeded(); r.window.contentView?.displayIfNeeded(); try await Task.sleep(for: .milliseconds(60)) }
    }

    private static func findScroll(_ view: NSView) -> NSScrollView? {
        if let s = view as? NSScrollView, s.documentView != nil { return s }
        return view.subviews.lazy.compactMap { findScroll($0) }.first
    }

    private func rig(rows: Int = 50, page given: String? = nil, earlier: Int = 0) async throws -> Rig {
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let feed = Feed()
        let page = #"{"items":[\#(given ?? items(earlier..<earlier + rows))],"start":\#(earlier),"end":\#(earlier + rows),"hasEarlier":\#(earlier > 0)}"#
        let older = #"{"items":[\#(items(0..<earlier))],"start":0,"end":\#(earlier),"hasEarlier":false}"#
        let more = #"{"items":[\#(items(earlier + rows..<earlier + rows + 1))],"start":0,"end":\#(earlier + rows + 1)}"#
        TerminalStub.reset { request in
            let query = request.url?.query ?? ""
            if query.contains("before") { return (200, older) }
            return query.contains("after") ? (200, feed.arrived ? more : #"{"items":[],"start":0,"end":\#(earlier + rows)}"#) : (200, page)
        }
        let model = ChatModel(chat: ChatContext(sessionID: "s1", client: GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self])))
        let under = Under()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: first), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.contentView = NSHostingView(rootView: Harness(model: model, under: under))
        window.layoutIfNeeded()
        let run = Task { await model.run() }
        for _ in 0..<60 where model.phase != .loaded { try await Task.sleep(for: .milliseconds(50)) }
        run.cancel()
        _ = try XCTUnwrap(Self.findScroll(try XCTUnwrap(window.contentView)))
        let r = Rig(window: window, model: model, under: under, feed: feed)
        try await settle(r, 25)
        return r
    }

    private func gap(_ r: Rig) -> CGFloat { r.scroll.documentView!.frame.height - r.scroll.contentView.bounds.maxY }

    /// A trackpad or wheel scroll as the system delivers it. A positive amount scrolls up.
    private func wheel(_ r: Rig, up amount: Int32) throws {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0))
        r.scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)))
    }

    /// Moves the thread as its scroll bar does. 0 is the top and 1 the end.
    private func drag(_ r: Rig, to end: Double) {
        let clip = r.scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: end * ((r.scroll.documentView?.frame.height ?? 0) - clip.bounds.height)))
        r.scroll.reflectScrolledClipView(clip)
    }

    private func element(_ r: Rig, saying words: String) -> NSObject? {
        func says(_ element: NSObject) -> Bool {
            ["accessibilityLabel", "accessibilityValue"].contains { name in
                let read = Selector((name))
                return element.responds(to: read) && (element.perform(read)?.takeUnretainedValue() as? String)?.contains(words) == true
            }
        }
        func walk(_ element: NSObject) -> NSObject? {
            if says(element) { return element }
            // SwiftUI's own nodes answer the selector and don't conform to the protocol.
            let read = Selector(("accessibilityChildren"))
            var children = element.responds(to: read) ? element.perform(read)?.takeUnretainedValue() as? [Any] ?? [] : []
            if children.isEmpty { children = (element as? NSView)?.subviews ?? [] }
            return children.lazy.compactMap { ($0 as? NSObject).flatMap(walk) }.first
        }
        return r.window.contentView.flatMap { walk($0) }
    }

    private func scrollToEndButton(_ r: Rig) -> NSObject? { element(r, saying: "Scroll to end") }

    /// Where a row's words sit in the thread: their bottom above its bottom edge, and their top below its top edge.
    /// The scroll bar can't say, as the end it knows can be past the last row.
    private func place(_ r: Rig, of words: String) throws -> (rise: CGFloat, drop: CGFloat) {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        let found = try XCTUnwrap(element(r, saying: words), "no row drawn says \(words)")
        let frame = try XCTUnwrap(found.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        let clip = r.scroll.contentView
        let thread = r.window.convertToScreen(clip.convert(clip.bounds, to: nil))
        return (frame.minY - thread.minY, thread.maxY - frame.maxY)
    }

    private func offersScrollToEnd(_ r: Rig) -> Bool { scrollToEndButton(r) != nil }

    /// Runs `change` and reports whether "Scroll to end" showed at any tick while the thread settled.
    private func letGoDuring(_ r: Rig, _ change: () throws -> Void) async throws -> Bool {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        try await settle(r, 2)
        try change()
        var shown = false
        for _ in 0..<40 {
            try await settle(r, 1)
            shown = shown || offersScrollToEnd(r)
        }
        return shown
    }

    private func arrives(_ r: Rig) async throws {
        r.feed.arrived = true
        r.model.chat.refresh()
        try await settle(r, 25)
    }

    func testTheThreadStartsAtItsEnd() async throws {
        let r = try await rig()
        XCTAssertEqual(gap(r), 0, accuracy: 1)
    }

    func testAShrinkingWindowKeepsTheEnd() async throws {
        let r = try await rig()
        let letGo = try await letGoDuring(r) { r.window.setContentSize(smaller) }
        XCTAssertFalse(letGo, "the thread offered Scroll to end while the window shrank")
        try await arrives(r)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "a message that arrived after the resize was not followed")
    }

    func testABoxGrowingUnderTheThreadKeepsTheEnd() async throws {
        let r = try await rig()
        let letGo = try await letGoDuring(r) { r.under.height = 200 }
        XCTAssertFalse(letGo, "the thread offered Scroll to end while a box grew under it")
        try await arrives(r)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "a message that arrived after the box grew was not followed")
    }

    func testAScrollUpByWheelLetsGoOfTheEnd() async throws {
        let r = try await rig()
        let letGo = try await letGoDuring(r) { try wheel(r, up: 300) }
        XCTAssertTrue(letGo, "the thread did not offer Scroll to end after a scroll up")
        let before = gap(r)
        try await arrives(r)
        XCTAssertGreaterThanOrEqual(gap(r), before, "a message that arrived while the reader was away pulled them to the end")
    }

    func testAPageUpLetsGoOfTheEnd() async throws {
        let r = try await rig()
        let letGo = try await letGoDuring(r) { r.scroll.pageUp(nil) }
        XCTAssertTrue(letGo, "the thread did not offer Scroll to end after a page up")
    }

    func testOneJumpToTheTopStaysThere() async throws {
        try await jumpToTheTop(try await rig(rows: 600))
    }

    /// The thread follows a resize by scrolling to its end in code, and that must not hold it there once the reader jumps away.
    func testOneJumpToTheTopStaysThereAfterAResize() async throws {
        let r = try await rig(rows: 600)
        for size in [smaller, first] {
            r.window.setContentSize(size)
            try await settle(r, 15)
        }
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the resizes left the thread short of its end")
        try await jumpToTheTop(r)
    }

    /// The jump lands on rows never measured, so the content changes size a moment later.
    private func jumpToTheTop(_ r: Rig) async throws {
        let letGo = try await letGoDuring(r) { drag(r, to: 0) }
        XCTAssertTrue(letGo, "the thread did not offer Scroll to end after a jump to the top")
        XCTAssertLessThan(r.scroll.contentView.bounds.minY, 1, "the thread left the top")
        try await arrives(r)
        XCTAssertLessThan(r.scroll.contentView.bounds.minY, 1, "a message that arrived pulled the reader off the top")
        drag(r, to: 1)
        try await settle(r, 20)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "a jump back to the end did not stay there")
        let stillAway = try await letGoDuring(r) {}
        XCTAssertFalse(stillAway, "the thread still offered Scroll to end at its end")
    }

    func testAThreadScrolledToItsTopStaysThereWhenTheWindowShrinks() async throws {
        let r = try await rig()
        for _ in 0..<25 { try wheel(r, up: 400); try await settle(r, 1) }
        try await settle(r, 10)
        XCTAssertGreaterThan(gap(r), 1000)
        r.window.setContentSize(smaller)
        try await settle(r, 40)
        XCTAssertGreaterThan(gap(r), 1000, "the thread jumped to its end")
    }

    /// The Mac's scroll bar, dragged or set by accessibility, moves the thread while its rows are still being measured.
    func testDraggingTheBarToTheEndKeepsTheEndThroughAResize() async throws {
        let fence = String(repeating: "`", count: 3)
        let text = (0..<14).map { "Block \($0) runs a command and this sentence wraps at the smaller size of the window here.\\n\\n\(fence)bash\\ndocker run --rm -it -v work:/work -w /work -e NODE_ENV=production node:20 npm run build\\n\(fence)" }.joined(separator: "\\n\\n")
        let r = try await rig(page: #"{"kind":"user","text":"Run it"},{"kind":"assistant","msgId":"m1","text":"\#(text)"}"#)
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        for end in [0.0, 1.0] {
            drag(r, to: end)
            try await settle(r, 20)
            for size in [first, smaller] {
                r.window.setContentSize(size)
                try await settle(r, 11)
                XCTAssertFalse(end == 1 && offersScrollToEnd(r), "the thread offered Scroll to end at its end")
            }
            if end == 0 { r.window.setContentSize(first); try await settle(r, 6) }
        }
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the resize left the thread short of its end")
    }

    /// The jump crosses rows the lazy stack has only sized by estimate, so the thread opens again at its real end.
    func testScrollToEndReachesTheEnd() async throws {
        let (tall, short) = (tallReply(8), #"{"kind":"user","text":"And again"}"#)
        let pages = [(50, items(0..<50), "Answer 49."), (1, tall, "Block 7"), (2, [tall, short].joined(separator: ","), "And again"), (52, [items(0..<50), tall, short].joined(separator: ","), "And again")]
        for (rows, page, last) in pages {
            let r = try await rig(rows: rows, page: page)
            let opened = try place(r, of: last).rise
            XCTAssertTrue((0..<160).contains(opened), "a chat of \(rows) rows opened with its last words \(opened) above the edge")
            for (n, jump) in ["button", "bar", "button", "bar"].enumerated() {
                try await leaveTheEnd(r, "in a chat of \(rows) rows, jump \(n + 1)")
                let before = r.scroll
                if jump == "bar" { drag(r, to: 1) } else { try pressScrollToEnd(r) }
                try await settle(r, 20)
                XCTAssertFalse(r.scroll === before, "the \(jump) did not open a chat of \(rows) rows again at its end")
                XCTAssertEqual(gap(r), 0, accuracy: 1, "the \(jump) left a chat of \(rows) rows short of its end")
                XCTAssertEqual(try place(r, of: last).rise, opened, accuracy: 2, "the \(jump) left the last words of a chat of \(rows) rows in the wrong place")
                let stillAway = try await letGoDuring(r) {}
                XCTAssertFalse(stillAway, "a chat of \(rows) rows still offered Scroll to end at its end")
            }
        }
    }

    /// A thread the reader comes back to has to hold its end again, as one that has only just opened does.
    func testAReaderBackAtTheEndStaysThereThroughAResize() async throws {
        let r = try await rig(rows: 50, page: tallChat)
        r.window.setContentSize(smaller)
        try await settle(r, 25)
        try await leaveTheEnd(r)
        drag(r, to: 1)
        try await settle(r, 40)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the jump back stopped short of the end")
        r.window.setContentSize(first)
        try await settle(r, 40)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the resize left the thread short of its end")
    }

    /// A scroll up too small to let go of the end must not stop the thread holding it once the reader is back.
    func testASmallScrollUpAndBackKeepsTheEndThroughAResize() async throws {
        let r = try await rig(rows: 50, page: tallChat)
        r.window.setContentSize(smaller)
        try await settle(r, 25)
        try wheel(r, up: 20)
        try await settle(r, 12)
        XCTAssertTrue((5...40).contains(gap(r)), "the small scroll up left the thread \(gap(r)) from its end")
        try wheel(r, up: -60)
        try await settle(r, 12)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the scroll back stopped short of the end")
        r.window.setContentSize(first)
        try await settle(r, 40)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the resize took the thread off its end")
    }

    func testLoadEarlierKeepsTheReadersRow() async throws {
        for rows in [50, 10] {
            let r = try await rig(rows: rows, earlier: 50)
            try await leaveTheEnd(r)
            let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
            _ = try XCTUnwrap(element(r, saying: "Load earlier")).perform(Selector(("accessibilityPerformPress")))
            NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced)
            try await settle(r, 40)
            XCTAssertEqual(r.model.rows.count, 50 + rows)
            let drop = try place(r, of: "question 50 ").drop
            XCTAssertTrue((-10..<80).contains(drop), "the reader's row in a chat of \(rows) rows is \(drop) below the thread's top")
            try pressScrollToEnd(r)
            try await settle(r, 20)
            XCTAssertEqual(gap(r), 0, accuracy: 1, "the button left a chat of \(rows) rows short of its end after Load earlier")
            r.window.setContentSize(smaller)
            try await settle(r, 25)
            XCTAssertEqual(gap(r), 0, accuracy: 1, "a resize took a chat of \(rows) rows off its end after Load earlier")
            try await arrives(r)
            XCTAssertEqual(gap(r), 0, accuracy: 1, "a message that arrived after Load earlier was not followed in a chat of \(rows) rows")
        }
    }

    /// The rows above are measured as the reader reaches them, which must neither pull the thread back to its end nor shift what they read.
    func testASlowScrollUpMovesTheThreadByWhatWasScrolled() async throws {
        for (name, page) in [("plain", items(0..<50)), ("tall", tallChat)] {
            let r = try await rig(rows: 50, page: page)
            for shrink in [false, true] {
                if shrink { r.window.setContentSize(smaller); try await settle(r, 25) }
                var scrolled: CGFloat = 0
                var worst: CGFloat = 0
                for step in Array(repeating: 6, count: 20) + Array(repeating: 150, count: 12) {
                    try wheel(r, up: Int32(step))
                    try await settle(r, 2)
                    scrolled += CGFloat(step)
                    worst = max(worst, abs(gap(r) - scrolled))
                }
                XCTAssertLessThan(worst, 3, "a scroll up in the \(name) chat, small window \(shrink), did not move the thread by what was scrolled")
                drag(r, to: 1)
                try await settle(r, 20)
            }
        }
    }

    func testAScrollUpRightAfterScrollToEndLetsGoOfTheEnd() async throws {
        let r = try await rig()
        try await leaveTheEnd(r)
        try pressScrollToEnd(r)
        try await settle(r, 6)
        let letGo = try await letGoDuring(r) { try wheel(r, up: 300) }
        XCTAssertTrue(letGo, "the thread held its end against a scroll up")
        XCTAssertGreaterThan(gap(r), 100, "the thread pulled the reader back to its end")
    }

    /// Only a jump opens the thread again, as a reader who scrolls there sees each row on the way.
    func testAWheelScrollToTheEndKeepsTheSameThread() async throws {
        let r = try await rig()
        try await leaveTheEnd(r)
        let before = r.scroll
        for _ in 0..<60 where gap(r) > 1 { try wheel(r, up: -300); try await settle(r, 1) }
        try await settle(r, 20)
        XCTAssertEqual(gap(r), 0, accuracy: 1, "the scroll stopped short of the end")
        XCTAssertTrue(r.scroll === before, "the scroll opened the thread again")
    }

    /// Goes up by wheel, as a jump of the bar over rows never measured doesn't always stay at the top.
    private func leaveTheEnd(_ r: Rig, _ when: String = "") async throws {
        for _ in 0..<60 where r.scroll.contentView.bounds.minY > 0 { try wheel(r, up: 400); try await settle(r, 1) }
        let offered = try await letGoDuring(r) {}
        XCTAssertTrue(offered, "the thread did not offer Scroll to end at its top \(when)")
    }

    private func pressScrollToEnd(_ r: Rig) throws {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        _ = try XCTUnwrap(scrollToEndButton(r)).perform(Selector(("accessibilityPerformPress")))
    }

    private var tallChat: String {
        (0..<25).map { #"{"kind":"user","text":"question \#($0) about the build"},"# + tallReply(4, id: "m\($0)") }.joined(separator: ",")
    }

    private func tallReply(_ blocks: Int, id: String = "tall") -> String {
        let fence = String(repeating: "`", count: 3)
        let text = (0..<blocks).map { "Block \($0) runs a command and its output is long enough to wrap here.\\n\\n\(fence)bash\\nnpm test -- upload\\n\(fence)" }.joined(separator: "\\n\\n")
        return #"{"kind":"assistant","msgId":"\#(id)","text":"\#(text)"}"#
    }
}
#endif
