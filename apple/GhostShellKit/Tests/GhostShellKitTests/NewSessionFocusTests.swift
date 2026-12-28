#if os(macOS)
import AppKit
@testable import GhostShellKit
import SwiftUI
import XCTest
@testable import GhostShellScreens

@MainActor
final class NewSessionFocusTests: XCTestCase {
    /// The window is never shown.
    func testABoxMadeBeforeItHasAWindowTakesTheFocusOnceItHasOne() async throws {
        TerminalStub.reset { _ in (200, "{}") }
        let address = ServerAddress("http://127.0.0.1:9/app")!, tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self])
        let model = ComposerModel.newSession(client: client, group: nil, refreshIndex: {}) { _ in }
        let host = NSHostingView(rootView: ComposerView(model: model, autofocus: true).frame(width: 600, height: 200).environment(AppModel(store: tokens, defaults: UserDefaults(suiteName: "NewSessionFocusTests")!)))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 200)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = host
        for _ in 0..<10 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(window.firstResponder is ComposerNSTextView, "the box has the focus, not \(String(describing: window.firstResponder))")
        XCTAssertTrue(model.focused)
    }
}
#endif
