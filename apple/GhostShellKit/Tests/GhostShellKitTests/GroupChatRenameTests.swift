#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// The `groups` Mac flow can't run in CI, so these draw a group's screen from the server's list, in a window that is never shown, and rename the group from its chat's head.
/// See https://github.com/kulesy/ghostshell/issues/523.
@MainActor
final class GroupChatRenameTests: XCTestCase {
    private let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    private let suite = "GroupChatRenameTests"
    private var window: NSWindow?
    private var app: AppModel?

    override func setUp() async throws { NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced) }

    override func tearDown() async throws {
        NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced)
        app?.setVisible(false)
        window?.contentView = nil
        (window, app) = (nil, nil)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func open(_ id: String) async throws {
        let list = """
        {"groups": [{"id": "g1", "name": "Work", "session": {"id": "c1"}, "sessions": []}], "sections": [{"id": "pinned", "session": {"id": "c2"}}],
         "features": {"groupSessions": true, "sectionSessions": true, "groupRename": true}}
        """
        TerminalStub.reset { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/api/sessions") { return (200, list) }
            return (200, path.hasSuffix("/messages") ? #"{"items":[],"start":0,"end":0,"hasEarlier":false}"# : "{}")
        }
        let address = ServerAddress("https://ghost.example.com/app")!, tokens = MemoryTokenStore()
        await tokens.save(String(repeating: "ab12", count: 16), for: address)
        let app = AppModel(store: tokens, defaults: UserDefaults(suiteName: suite)!)
        app.enter(GhostShellClient(address: address, store: tokens, protocols: [TerminalStub.self]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = NSHostingView(rootView: GroupScreen(id: id).environment(app).environment(app.toasts).frame(width: 960, height: 600))
        (self.app, self.window) = (app, window)
    }

    /// Lets the window draw until `done`, for at most 10 seconds.
    @discardableResult
    private func settle(until done: () -> Bool) async throws -> Bool {
        for _ in 0..<100 {
            window?.layoutIfNeeded()
            window?.contentView?.displayIfNeeded()
            if done() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// Everything on screen by the words a screen reader has for it.
    private func elements() -> [(words: String, element: NSObject)] {
        // SwiftUI's own nodes answer these selectors and don't conform to the protocol.
        func read(_ element: NSObject, _ name: String) -> Any? {
            let selector = Selector((name))
            return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
        }
        var found: [(words: String, element: NSObject)] = []
        func walk(_ element: NSObject) {
            for name in ["accessibilityLabel", "accessibilityValue"] {
                if let words = read(element, name) as? String, !words.isEmpty { found.append((words, element)) }
            }
            var children = read(element, "accessibilityChildren") as? [Any] ?? []
            if children.isEmpty { children = (element as? NSView)?.subviews ?? [] }
            for case let child as NSObject in children { walk(child) }
        }
        if let view = window?.contentView { walk(view) }
        return found
    }

    private func field(in view: NSView?) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view?.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    private func shows(_ words: String) -> Bool { elements().contains { $0.words == words } }

    private func renames() -> [Data] {
        TerminalStub.requests().filter { $0.request.url?.path.hasSuffix("/api/layout/group/rename") == true }.map(\.body)
    }

    func testAGroupsOwnChatRenamesTheGroup() async throws {
        try await open("g1")
        let drawn = try await settle { shows("Rename group") }
        XCTAssertTrue(drawn, "no pencil in the head, which shows \(elements().map(\.words))")
        let pencil = try XCTUnwrap(elements().first { $0.words == "Rename group" }?.element)
        _ = pencil.perform(Selector(("accessibilityPerformPress")))
        let opened = try await settle { field(in: window?.contentView) != nil }
        XCTAssertTrue(opened, "the pencil opened no field")
        // SwiftUI's own focus request does nothing in a window that is never shown.
        window?.makeFirstResponder(field(in: window?.contentView))
        // The field selects its text a beat after it opens.
        try await Task.sleep(for: .milliseconds(400))
        let editor = try XCTUnwrap(window?.firstResponder as? NSTextView)
        XCTAssertEqual(editor.string, "Work")
        editor.insertText("Build", replacementRange: NSRange(location: 0, length: 4))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await settle { !renames().isEmpty }
        XCTAssertEqual(try renames().map { try JSONDecoder().decode([String: String].self, from: $0) }, [["id": "g1", "name": "Build"]])
    }

    func testABuiltInSectionsChatHasNoPencil() async throws {
        try await open("pinned")
        let drawn = try await settle { shows("Section session") }
        XCTAssertTrue(drawn, "the chat's head did not draw, only \(elements().map(\.words))")
        XCTAssertFalse(elements().contains { $0.words.hasPrefix("Rename") })
    }
}
#endif
