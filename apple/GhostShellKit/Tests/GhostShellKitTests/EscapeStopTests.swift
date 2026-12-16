#if os(macOS)
import AppKit
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class EscapeStopTests: XCTestCase {
    /// Stands for whatever follows the window in its responder chain, and counts the keys that reach it.
    private final class Behind: NSResponder {
        var keys: [UInt16] = []
        override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
    }

    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
    private let behind = Behind()
    private let anchor = EscapeStop.Anchor()

    private func open(_ state: String) async -> ChatContext {
        let address = ServerAddress("https://ghost.example.com/app")!, tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let chat = ChatContext(sessionID: "escape-\(state)", client: GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self]), session: ChatSessionInfo(id: "escape-\(state)", cwd: "/h/x"))
        chat.apply(status: ChatStatus(state: state == "busy" ? .working : .idle))
        window.isReleasedWhenClosed = false
        window.nextResponder = behind
        window.contentView?.addSubview(anchor)
        anchor.end.model = ComposerModel.of(chat, refreshIndex: {})
        return chat
    }

    private func key(_ code: UInt16, _ characters: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 100, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private func stops() -> Int { TerminalStub.requests().filter { $0.request.url?.path.hasSuffix("/stop") == true }.count }

    func testAnEscapeAnIdleChatHasNoUseForEndsInSilence() async {
        TerminalStub.reset { _ in (200, #"{"state":"idle"}"#) }
        _ = await open("idle")
        window.nextResponder?.keyDown(with: key(53, "\u{1b}"))
        anchor.end.cancelOperation(nil)
        XCTAssertEqual(behind.keys, [])
        XCTAssertEqual(stops(), 0)
        window.nextResponder?.keyDown(with: key(0, "a"))
        XCTAssertEqual(behind.keys, [0], "any other key goes on down the chain")
    }

    func testOnePressThatComesTwiceStopsABusyChatOnce() async throws {
        TerminalStub.reset { _ in (200, #"{"state":"idle"}"#) }
        _ = await open("busy")
        window.nextResponder?.keyDown(with: key(53, "\u{1b}"))
        window.nextResponder?.keyDown(with: key(53, "\u{1b}"))
        for _ in 0..<300 where stops() == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(stops(), 1)
        XCTAssertEqual(behind.keys, [])
    }
}
#endif
