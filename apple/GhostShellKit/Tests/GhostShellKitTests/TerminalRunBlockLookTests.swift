#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// The run block as the page draws it: output lines 1.125rem apart (`.run-out` is 0.75rem on a 1.5 line) and a grey output fill that runs square to the block's edge.
@MainActor
final class TerminalRunBlockLookTests: XCTestCase {
    private let width: CGFloat = 400

    private func block(lines: Int) throws -> (host: NSHostingView<AnyView>, window: NSWindow) {
        let text = (1...lines).map { "line \($0)" }.joined(separator: "\\n")
        let json = #"{"id":"r1","command":"ls","cwd":"/work/example","source":"panel","startedAt":1000,"endedAt":2000,"exitCode":0,"running":false,"output":[{"stream":"out","text":"\#(text)\\n"}]}"#
        let run = try JSONDecoder().decode(TerminalRun.self, from: Data(json.utf8))
        let address = ServerAddress("https://ghost.example.com/app")!
        let chat = ChatContext(sessionID: "s1", client: GhostShellClient(address: address, store: MemoryTokenStore(), protocols: [TerminalStub.self]))
        let store = TerminalStore(chat: chat)
        let view = TerminalRunBlock(run: run, home: "/Users/example", store: store).padding(20).frame(width: width).background(Color.white)
        let host = NSHostingView(rootView: AnyView(view))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        return (host, window)
    }

    private func settle(_ host: NSView) async throws {
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(60)) }
    }

    func testOutputLinesSitOnThePagesLine() async throws {
        var heights: [Double] = []
        for lines in [3, 33] {
            let (host, _) = try block(lines: lines)
            try await settle(host)
            heights.append(host.fittingSize.height)
        }
        XCTAssertEqual((heights[1] - heights[0]) / 30, 1.125 * GhostMetrics.current.rem, accuracy: 0.06, "output lines are not 1.125rem apart")
    }

    func testTheOutputFillRunsSquareToTheBlocksEdge() async throws {
        let (host, _) = try block(lines: 4)
        try await settle(host)
        host.frame = NSRect(x: 0, y: 0, width: width, height: host.fittingSize.height)
        try await settle(host)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = Double(rep.pixelsWide) / width
        func grey(_ x: Int, _ y: Int) -> Double { (rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 0) * 255 }
        let middle = rep.pixelsWide / 2
        // The output fill is the darkest flat grey of the block, found down the middle of the box.
        let fill = (0..<rep.pixelsHigh).map { grey(middle, $0) }.filter { $0 > 200 && $0 < 245 }.max() ?? 0
        XCTAssertGreaterThan(fill, 0, "no output fill found")
        func rows(at x: Int) -> Int { (0..<rep.pixelsHigh).filter { abs(grey(x, $0) - fill) < 1 }.count }
        let edge = rep.pixelsWide - Int(20 * scale) - Int(2 * scale)
        let inside = rep.pixelsWide - Int(20 * scale) - Int(9 * scale)
        XCTAssertEqual(rows(at: edge), rows(at: inside), "the fill is cut short at the block's edge")
    }
}
#endif
