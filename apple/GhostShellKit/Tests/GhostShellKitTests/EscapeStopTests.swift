#if os(macOS)
import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class EscapeStopTests: XCTestCase {
    /// Stands for the window SwiftUI makes. `NSWindow` has an answer of its own, so only a subclass can be given another.
    private final class Window: NSWindow {
        /// SwiftUI ignores shortcuts in a window that is not on screen, and the tests never show one.
        override var isVisible: Bool { true }
    }

    private let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
    private let anchor = EscapeStop.Anchor()

    private func open(_ state: String) async -> ChatContext {
        let address = ServerAddress("https://ghost.example.com/app")!, tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let chat = ChatContext(sessionID: "escape-\(state)", client: GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self]), session: ChatSessionInfo(id: "escape-\(state)", cwd: "/h/x"))
        chat.apply(status: ChatStatus(state: state == "busy" ? .working : .idle))
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(anchor)
        anchor.model = ComposerModel.of(chat, refreshIndex: {})
        return chat
    }

    /// Where AppKit takes an Escape that no view in the window used.
    private func escape() { window.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }

    /// Makes an Escape press the event the app is handling. Nothing hears it until `escape()`.
    private func pressEscape() throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        NSApplication.shared.postEvent(key, atStart: true)
        _ = NSApp.nextEvent(matching: .keyDown, until: .now, inMode: .default, dequeue: true)
    }

    private func stops() -> Int { TerminalStub.requests().filter { $0.request.url?.path.hasSuffix("/stop") == true }.count }

    private func settle() async throws {
        for _ in 0..<300 where stops() == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
    }

    func testTheWindowStopsABusyChatOnEscape() async throws {
        TerminalStub.reset { _ in (200, #"{"state":"idle"}"#) }
        _ = await open("busy")
        escape()
        try await settle()
        XCTAssertEqual(stops(), 1)
    }

    func testEscapeClosesWhatIsOpenOverABusyChatAndLeavesTheChatRunning() async throws {
        TerminalStub.reset { _ in (200, #"{"state":"idle"}"#) }
        let chat = await open("busy")
        var closed = 0
        let viewer = NSHostingView(rootView: Button("Close") { closed += 1 }.keyboardShortcut(.escape, modifiers: []))
        viewer.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
        window.contentView?.addSubview(viewer)
        let box = NSTextView(frame: NSRect(x: 0, y: 50, width: 100, height: 40))
        let words = ComposerTextView.Coordinator(ComposerModel.of(chat, refreshIndex: {}))
        window.contentView?.addSubview(box)
        for _ in 0..<5 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        window.makeFirstResponder(box)
        try pressEscape()
        escape()
        XCTAssertEqual(closed, 1, "with the focus in some other text box")
        XCTAssertTrue(words.textView(box, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(closed, 2, "with the focus in the message box")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(stops(), 0)
    }

    /// A web view sends a key its page did not use back through the window, so offering it to the window's buttons must not start the round again.
    func testAFocusedWebViewHearsEscapeOnceAndTheChatStops() async throws {
        TerminalStub.reset { _ in (200, #"{"state":"idle"}"#) }
        _ = await open("busy")
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        window.contentView?.addSubview(web)
        web.loadHTMLString("<script>heard = 0; addEventListener('keydown', () => heard++)</script>", baseURL: nil)
        for _ in 0..<300 {
            if let heard = try? await web.evaluateJavaScript("heard") as? Int, heard == 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        window.makeFirstResponder(web)
        try pressEscape()
        web.keyDown(with: try XCTUnwrap(NSApp.currentEvent))
        try await settle()
        let heard = try await web.evaluateJavaScript("heard") as? Int
        XCTAssertEqual(heard, 1)
        XCTAssertEqual(stops(), 1)
    }

    func testEscapeStopsNothingInAnIdleChatOrOnceTheChatHasLeftTheWindow() async throws {
        TerminalStub.reset { _ in (200, #"{"state":"idle"}"#) }
        _ = await open("idle")
        escape()
        _ = await open("busy")
        anchor.removeFromSuperview()
        escape()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(stops(), 0)
    }
}
#endif
