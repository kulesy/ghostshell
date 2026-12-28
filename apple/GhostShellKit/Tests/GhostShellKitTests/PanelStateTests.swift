import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// Mirrors test/panel-state.test.mjs: what is kept per chat, the one width, and the panel that opens by itself.
@MainActor
final class PanelStateTests: XCTestCase {
    private func suite() -> UserDefaults {
        UserDefaults(suiteName: "com.kulesy.ghostshell.test.panels.\(UUID().uuidString)")!
    }

    func testAChatWithNothingSavedIsClosedOnTheTerminal() {
        let state = PanelState(defaults: suite())
        XCTAssertEqual(state.choice("a"), PanelState.closed)
        XCTAssertFalse(state.isSaved("a"))
    }

    func testTheOpenStateAndTabAreKeptPerChatAndSurviveANewReader() {
        let defaults = suite()
        let state = PanelState(defaults: defaults)
        state.show("a", .file)
        state.show("b", .subs)
        state.hide("b")
        let reread = PanelState(defaults: defaults)
        XCTAssertEqual(reread.choice("a"), .init(open: true, tab: .file))
        XCTAssertEqual(reread.choice("b"), .init(open: false, tab: .subs))
    }

    func testOnlyTheNewest100ChatsAreKept() {
        let state = PanelState(defaults: suite())
        for number in 0..<(PanelState.kept + 5) { state.show("c\(number)", .terminal) }
        XCTAssertFalse(state.isSaved("c0"))
        XCTAssertFalse(state.isSaved("c4"))
        XCTAssertTrue(state.isSaved("c5"))
        XCTAssertTrue(state.isSaved("c\(PanelState.kept + 4)"))
    }

    func testAPanelThatOpenedByItselfIsNotSavedAndGoesWhenTakenBack() {
        let defaults = suite()
        let state = PanelState(defaults: defaults)
        state.openQuietly("a", .subs)
        XCTAssertEqual(state.choice("a"), .init(open: true, tab: .subs))
        XCTAssertFalse(state.isSaved("a"))
        XCTAssertFalse(PanelState(defaults: defaults).choice("a").open)
        state.closeQuietly("a")
        XCTAssertEqual(state.choice("a"), PanelState.closed)
    }

    func testAChatTheOwnerHasClosedIsNotOpenedByItself() {
        let state = PanelState(defaults: suite())
        state.show("a", .subs)
        state.hide("a")
        state.openQuietly("a", .subs)
        XCTAssertFalse(state.choice("a").open)
    }

    func testPickingATabOnAnAutoOpenedPanelKeepsItAutoOpened() {
        let state = PanelState(defaults: suite())
        state.openQuietly("a", .subs)
        state.select("a", .terminal)
        XCTAssertEqual(state.choice("a"), .init(open: true, tab: .terminal))
        XCTAssertFalse(state.isSaved("a"))
        state.show("a", .file)
        XCTAssertTrue(state.isSaved("a"))
    }

    func testTheButtonOpensClosesAndSwitchesAsThePageDoes() {
        let state = PanelState(defaults: suite())
        state.toggle("a", .subs, shown: nil)
        XCTAssertEqual(state.choice("a"), .init(open: true, tab: .subs))
        state.toggle("a", .terminal, shown: .subs)
        XCTAssertEqual(state.choice("a"), .init(open: true, tab: .terminal))
        state.toggle("a", .terminal, shown: .terminal)
        XCTAssertEqual(state.choice("a"), .init(open: false, tab: .terminal))
    }

    func testTheWidthIsOneForAllChatsAndSavedOnlyWhenADragEnds() {
        let defaults = suite()
        let state = PanelState(defaults: defaults)
        XCTAssertEqual(state.width, PanelRules.fallback)
        state.setWidth(500.4, keep: false)
        XCTAssertEqual(state.width, 500)
        XCTAssertEqual(PanelState(defaults: defaults).width, PanelRules.fallback)
        state.setWidth(520)
        XCTAssertEqual(PanelState(defaults: defaults).width, 520)
    }

    func testOnlyAPanelTheOwnerOpenedAsksForTheKeyboardAndOnce() {
        let state = PanelState(defaults: suite())
        state.openQuietly("a", .subs)
        XCTAssertFalse(state.takeWant("a"))
        state.toggle("a", .terminal, shown: .subs)
        XCTAssertFalse(state.takeWant("b"))
        XCTAssertTrue(state.takeWant("a"))
        XCTAssertFalse(state.takeWant("a"))
    }

    func testATabThisBuildDoesNotKnowIsDroppedAndTheRestKept() {
        let defaults = suite()
        let json = #"[{"id":"a","choice":{"open":true,"tab":"ghost"}},{"id":"b","choice":{"open":true,"tab":"file"}}]"#
        defaults.set(Data(json.utf8), forKey: "panel.byId")
        let state = PanelState(defaults: defaults)
        XCTAssertFalse(state.isSaved("a"))
        XCTAssertEqual(state.choice("b"), .init(open: true, tab: .file))
    }

    func testNothingIsKeptWithoutDefaults() {
        let state = PanelState()
        state.show("a", .file)
        XCTAssertEqual(state.choice("a"), .init(open: true, tab: .file))
    }
}
