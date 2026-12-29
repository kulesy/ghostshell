import SwiftUI
import XCTest
@testable import GhostShellScreens

@MainActor
final class NavigatorOverlayTests: XCTestCase {
    func testALayerComesDownOnlyForItsOwner() {
        let navigator = Navigator()
        navigator.raise("force", AnyView(Text("Force restart")))
        navigator.lower("viewer")
        XCTAssertNotNil(navigator.overlay, "a chat's viewer leaving must not remove the dialog")
        navigator.lower("force")
        XCTAssertNil(navigator.overlay)
    }

    func testTheNewestLayerWinsAndTakesItsOwnKeys() {
        let navigator = Navigator()
        navigator.raise("force", keys: { _ in false }, AnyView(Text("Force restart")))
        navigator.raise("viewer", blur: true, keys: { $0 == .escape }, AnyView(Text("Picture")))
        XCTAssertTrue(navigator.overlayBlur)
        XCTAssertEqual(navigator.overlayKeys?(.escape), true)
        XCTAssertEqual(navigator.overlayKeys?(.left), false)
        navigator.lower("force")
        XCTAssertNotNil(navigator.overlay)
        navigator.lower("viewer")
        XCTAssertNil(navigator.overlayKeys)
    }

    func testClearDropsAStaleLayer() {
        let navigator = Navigator()
        navigator.raise("force", AnyView(Text("Force restart")))
        navigator.clear()
        XCTAssertNil(navigator.overlay)
        navigator.lower("force")
        XCTAssertNil(navigator.overlay)
    }

    func testFindDoesNothingOverTheViewerOrTheForceQuestion() {
        let navigator = Navigator()
        for owner in ["viewer", "force"] {
            navigator.raise(owner, AnyView(Text("Layer")))
            navigator.toggleSearch()
            XCTAssertFalse(navigator.searching)
            XCTAssertNotNil(navigator.overlay)
            navigator.lower(owner)
        }
    }

    func testEscClosesSearchAndTheOtherKeysPassOn() {
        let navigator = Navigator()
        navigator.toggleSearch()
        XCTAssertEqual(navigator.overlayKeys?(.left), false)
        XCTAssertTrue(navigator.searching)
        XCTAssertEqual(navigator.overlayKeys?(.escape), true)
        XCTAssertFalse(navigator.searching)
    }

    func testOnlyAStartedSessionHandsTheFocusToItsBox() {
        let navigator = Navigator()
        navigator.openSession("new", focusingComposer: true)
        XCTAssertEqual(navigator.focusOnOpen, "new")
        navigator.openSession("other")
        XCTAssertNil(navigator.focusOnOpen, "a chat opened from the sidebar leaves the focus in the list")
    }

    #if os(macOS)
    /// The viewer's arrows and Esc once went to whatever held the focus, and beeped.
    func testTheLayerTakesItsKeysAfterFocusMovesBehindIt() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20)), anchor = LayerAnchor()
        window.contentView?.addSubview(text)
        window.contentView?.addSubview(anchor)
        window.makeFirstResponder(text)
        var taken: [LayerKey] = []
        anchor.keys = { taken.append($0); return true }
        anchor.content = AnyView(Text("Picture"))
        anchor.apply()
        window.makeFirstResponder(text)
        let right = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
        XCTAssertTrue(anchor.takes(right))
        XCTAssertEqual(taken, [.right])
        XCTAssertTrue(window.firstResponder is WindowLayerView)
        anchor.content = nil
        anchor.apply()
        XCTAssertTrue(window.firstResponder === text, "closing the layer gives the focus back")
        XCTAssertFalse(anchor.takes(right))
    }
    #endif
}
