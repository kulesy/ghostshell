#if os(macOS)
import AppKit
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// The page's number keys pick a model while its menu is open, and only then.
@MainActor
final class ModelMenuKeysTests: XCTestCase {
    private let keys = ["Opus 5.5": "1", "Fable 5.2": "2"]

    private func menu(_ titles: [String]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for title in titles { menu.addItem(withTitle: title, action: nil, keyEquivalent: "") }
        return menu
    }

    private func takesTwo(_ menu: NSMenu) -> Bool {
        menu.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                         characters: "2", charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19)!)
    }

    func testTheModelsTakeTheirNumbersOnlyWhileTheMenuIsOpen() {
        let models = menu(["Opus 5.5", "Fable 5.2", "More models"])
        XCTAssertFalse(takesTwo(models))
        ModelMenuKeys.opened(models, keys: keys)
        XCTAssertEqual(models.items.map(\.keyEquivalent), ["1", "2", ""])
        XCTAssertTrue(takesTwo(models))
        ModelMenuKeys.closed(models, keys: keys)
        XCTAssertEqual(models.items.map(\.keyEquivalent), ["", "", ""])
        XCTAssertFalse(takesTwo(models))
    }

    func testAnotherMenuGetsNoNumbers() {
        let other = menu(["Opus 5.5", "Rename"])
        ModelMenuKeys.opened(other, keys: keys)
        XCTAssertEqual(other.items.map(\.keyEquivalent), ["", ""])
        ModelMenuKeys.closed(other, keys: keys)
    }
}
#endif
