#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class TerminalPanelViewTests: XCTestCase {
    private let address = ServerAddress("https://ghost.example.com/app")!

    /// The runs the shots fixture serves, the first of them 2500 lines long, so its block is far taller than the others.
    private func fixtureBody() -> String {
        let lines = (1...2500).map { "build step \($0): compiled module-\($0).js in \(($0 - 1) * 7 % 90 + 10) ms\n" }
        let long = stride(from: 0, to: lines.count, by: 250).map {
            #"{"stream":"out","text":"\#(lines[$0..<min($0 + 250, lines.count)].joined().replacingOccurrences(of: "\n", with: "\\n"))"}"#
        }.joined(separator: ",")
        func run(_ id: String, _ command: String, running: Bool, output: String) -> String {
            #"{"id":"\#(id)","command":"\#(command)","cwd":"/work/example","source":"panel","startedAt":1000,"endedAt":\#(running ? "null" : "2000"),"exitCode":\#(running ? "null" : "0"),"signal":null,"stopped":false,"running":\#(running),"truncated":false,"delivered":null,"output":[\#(output)]}"#
        }
        let runs = [
            run("r1", "npm run build", running: false, output: long),
            run("r2", "npm test", running: false, output: #"{"stream":"out","text":"\u001b[32m\u2713\u001b[0m uploads a file\n"}"#),
            run("r3", "npm run dev", running: true, output: #"{"stream":"out","text":"> example dev\n"}"#),
        ]
        return #"{"cwd":"/work/example","home":"/Users/example","runs":[\#(runs.joined(separator: ","))]}"#
    }

    /// Before the chat says it has a terminal, the head keeps the button's place at the button's own size, so Archive and Subagents do not move when it lands.
    func testTheToggleHoldsItsPlaceUntilTheTerminalIsKnown() {
        let tokens = MemoryTokenStore()
        let chat = ChatContext(sessionID: "s1", client: GhostShellClient(address: address, store: tokens))
        func size(holdsPlace: Bool) -> NSSize { NSHostingView(rootView: TerminalToggle(chat: chat, holdsPlace: holdsPlace)).fittingSize }
        let held = size(holdsPlace: true)
        XCTAssertEqual(size(holdsPlace: false).width, 0, "a group's own chat has no terminal, so it keeps no place")
        chat.terminalAvailable = true
        let shown = size(holdsPlace: true)
        XCTAssertGreaterThan(shown.width, 0)
        XCTAssertEqual(held, shown)
    }

    /// The panel opens scrolled to its end, so the last run, the one still going, is on screen however tall the runs above it are.
    func testThePanelOpensOnItsLastRunWhateverTheHeightOfTheOnesAboveIt() async throws {
        let body = fixtureBody()
        TerminalStub.reset { _ in (200, body) }
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let chat = ChatContext(sessionID: "s1", client: GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self]))
        chat.terminalAvailable = true
        chat.terminalOpen = true
        // The input line reads the app from the environment, as it does in the chat screen.
        let app = AppModel(store: tokens, defaults: UserDefaults(suiteName: "TerminalPanelViewTests")!)
        let host = NSHostingView(rootView: TerminalPanel(chat: chat).environment(app).frame(width: 700, height: 470))
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 700, height: 470), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        for _ in 0..<60 { try await Task.sleep(for: .milliseconds(50)) }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        chat.close()
        XCTAssertEqual(chat.terminal.state.runs.map(\.command), ["npm run build", "npm test", "npm run dev"])
        // The block of the last run sits just above the input line, so a band of the panel holds more than its one flat background colour.
        var colours = Set<UInt32>()
        let top = Int(Double(rep.pixelsHigh) * 0.43), bottom = Int(Double(rep.pixelsHigh) * 0.57)
        for y in stride(from: top, to: bottom, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 3) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                colours.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255))
            }
        }
        XCTAssertGreaterThan(colours.count, 4, "the band where the last run's block belongs is blank")
    }

    /// An AppKit scroll view draws over a SwiftUI overlay, which left the empty panel blank.
    func testTheEmptyPanelShowsItsNoteInTheMiddle() async throws {
        TerminalStub.reset { _ in (200, #"{"cwd":"/work/example","home":"/Users/example","runs":[]}"#) }
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let chat = ChatContext(sessionID: "s1", client: GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self]))
        chat.terminalAvailable = true
        let app = AppModel(store: tokens, defaults: UserDefaults(suiteName: "TerminalPanelViewTests")!)
        let host = NSHostingView(rootView: TerminalPanel(chat: chat).environment(app).frame(width: 700, height: 470).background(Color.white))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 470), styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        for _ in 0..<20 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        chat.close()
        let inked = (rep.pixelsHigh / 3..<rep.pixelsHigh * 3 / 5).contains { y in
            (0..<rep.pixelsWide).contains { x in (rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 1) < 0.7 }
        }
        XCTAssertTrue(inked, "the empty panel shows no note")
    }

    private struct Covered: View {
        let chat: ChatContext
        var body: some View {
            VStack { Color.clear; ComposerHost(chat: chat) }
                .overlay { if chat.terminalOpen { TerminalPanel(chat: chat).accessibilityAddTraits(.isModal) } }
        }
    }

    /// The app's own nesting. Without the split view and the stack the message box gives the focus up either way.
    private struct CoveredChat: View {
        let chat: ChatContext
        var body: some View {
            NavigationSplitView { Text("Sidebar") } detail: { NavigationStack { Covered(chat: chat) } }
                .frame(width: 960, height: 600)
        }
    }

    /// Accessibility is on for VoiceOver and for the shots, and the message box then kept the focus as the panel opened over it. The window is never shown.
    func testTheCommandBoxTakesTheFocusFromTheMessageBoxWithAccessibilityOn() async throws {
        TerminalStub.reset { _ in (200, #"{"cwd":"/work/example","home":"/Users/example","runs":[]}"#) }
        let tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let chat = ChatContext(sessionID: "s1", client: GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self]))
        chat.terminalAvailable = true
        let app = AppModel(store: tokens, defaults: UserDefaults(suiteName: "TerminalPanelViewTests")!)
        // A chat's box takes the focus only when a started session hands it on.
        app.navigator.openSession("s1", focusingComposer: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = NSHostingView(rootView: CoveredChat(chat: chat).environment(app))
        func settle() async throws {
            for _ in 0..<12 { window.layoutIfNeeded(); window.contentView?.displayIfNeeded(); try await Task.sleep(for: .milliseconds(60)) }
        }
        func walk(_ element: NSObject) {
            // SwiftUI's own nodes answer the selector and don't conform to the protocol.
            let read = Selector(("accessibilityChildren"))
            var children = element.responds(to: read) ? element.perform(read)?.takeUnretainedValue() as? [Any] ?? [] : []
            if children.isEmpty { children = (element as? NSView)?.subviews ?? [] }
            for case let child as NSObject in children { walk(child) }
        }
        try await settle()
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        walk(try XCTUnwrap(window.contentView))
        try await settle()
        XCTAssertTrue(window.firstResponder is ComposerNSTextView, "the message box starts with the focus")
        chat.terminalOpen = true
        try await settle()
        chat.close()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "nothing that takes text has the focus")
        XCTAssertFalse(editor is ComposerNSTextView, "the message box kept the focus")
    }
}
#endif
