#if os(macOS)
import AppKit
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class EscapeStopTests: XCTestCase {
    /// Stands for the window SwiftUI makes. `NSWindow` has an answer of its own, so only a subclass can be given another.
    private final class Window: NSWindow {}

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
