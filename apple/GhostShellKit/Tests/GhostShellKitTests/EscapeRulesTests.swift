import XCTest
@testable import GhostShellKit

final class EscapeRulesTests: XCTestCase {
    func testEscapeStopsABusyChatNothingHasUsedTheKeyIn() {
        XCTAssertTrue(EscapeRules.stops(draft: false, busy: true, composing: false, used: false))
    }

    func testEscapeDoesNotStopADraftAnIdleChatOrAComposingInputMethod() {
        XCTAssertFalse(EscapeRules.stops(draft: true, busy: true, composing: false, used: false))
        XCTAssertFalse(EscapeRules.stops(draft: false, busy: false, composing: false, used: false))
        XCTAssertFalse(EscapeRules.stops(draft: false, busy: true, composing: true, used: false))
    }

    func testEscapeDoesNotStopWhenAMenuPanelViewerOrCommandModeHasUsedIt() {
        XCTAssertFalse(EscapeRules.stops(draft: false, busy: true, composing: false, used: true))
    }
}
