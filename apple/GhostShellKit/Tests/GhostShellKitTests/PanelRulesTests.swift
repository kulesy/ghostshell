import XCTest
@testable import GhostShellKit

/// Mirrors the side panel cases of test/terminal-rules.test.mjs. The cases are the page's own.
final class PanelRulesTests: XCTestCase {
    func testThePanelCoversTheChatBelow704AndSitsBesideItFrom704() {
        XCTAssertEqual(PanelRules.mode(PanelRules.overBelow), .side)
        XCTAssertEqual(PanelRules.mode(PanelRules.overBelow - 1), .over)
        XCTAssertEqual(PanelRules.mode(390), .over)
        XCTAssertEqual(PanelRules.mode(1200), .side)
    }

    func testTheWidthIsHeldBetweenTheLeastAndWhatLeavesTheChatItsRoom() {
        XCTAssertEqual(PanelRules.clamp(448, 1000), 448)
        XCTAssertEqual(PanelRules.clamp(100, 1000), PanelRules.min)
        XCTAssertEqual(PanelRules.clamp(900, 1000), 1000 - PanelRules.chatMin)
        XCTAssertEqual(PanelRules.clamp(nil, 1000), PanelRules.fallback)
        XCTAssertEqual(PanelRules.clamp(.nan, 1000), PanelRules.fallback)
        XCTAssertEqual(PanelRules.clamp(400.6, 1000), 401)
        XCTAssertEqual(PanelRules.widest(704), 384)
        XCTAssertEqual(PanelRules.widest(500), PanelRules.min, "a pane with no room still gives the panel its least")
    }

    func testTheResizeHandleKeysMoveTheEdgeAndStopAtTheEnds() {
        func by(_ key: PanelKey, shift: Bool = false, _ width: Double = 400) -> Double { PanelRules.widthByKey(key, shift: shift, width: width, paneWidth: 1000) }
        XCTAssertEqual(by(.left), 400 + PanelRules.step)
        XCTAssertEqual(by(.right), 400 - PanelRules.step)
        XCTAssertEqual(by(.left, shift: true), 400 + PanelRules.bigStep)
        XCTAssertEqual(by(.home), PanelRules.min)
        XCTAssertEqual(by(.end), 1000 - PanelRules.chatMin)
        XCTAssertEqual(by(.left, shift: true, 650), 1000 - PanelRules.chatMin, "a step stops at the widest")
        XCTAssertEqual(by(.right, shift: true, 300), PanelRules.min, "and at the narrowest")
    }

    func testTabsAreOfferedInThePagesOrder() {
        XCTAssertEqual(PanelRules.tabs(subs: true, terminal: true, file: true), [.subs, .terminal, .file])
        XCTAssertEqual(PanelRules.tabs(subs: true), [.subs])
        XCTAssertEqual(PanelRules.tabs(subs: true, file: true), [.subs, .file])
        XCTAssertEqual(PanelRules.tabs(terminal: true, file: true), [.terminal, .file])
        XCTAssertEqual(PanelRules.tabs(terminal: true), [.terminal])
        XCTAssertEqual(PanelRules.tabs(file: true), [.file])
        XCTAssertEqual(PanelRules.tabs(), [])
        XCTAssertEqual(PanelRules.tabs(subs: true, agents: true, terminal: true, file: true), [.subs, .agents, .terminal, .file], "Subagents sit between the sub sessions and the terminal")
        XCTAssertEqual(PanelRules.tabs(agents: false, terminal: true), [.terminal])
    }

    func testTheTabOnShowFallsBackToTheFirstTheChatOffers() {
        XCTAssertEqual(PanelRules.shown(.file, in: [.terminal, .file]), .file)
        XCTAssertEqual(PanelRules.shown(.file, in: [.terminal]), .terminal, "a closed file leaves the terminal")
        XCTAssertEqual(PanelRules.shown(.terminal, in: [.file]), .file)
        XCTAssertNil(PanelRules.shown(.terminal, in: []))
        XCTAssertEqual(PanelRules.shown(.file, in: [.subs, .terminal]), .subs, "a closed file leaves the first tab when there is no terminal")
    }

    func testThePanelIsNamedForTheTabsItHolds() {
        XCTAssertEqual(PanelRules.name([.subs, .terminal, .file]), "Sub sessions, terminal and file")
        XCTAssertEqual(PanelRules.name([.subs, .terminal]), "Sub sessions and terminal")
        XCTAssertEqual(PanelRules.name([.terminal, .file]), "Terminal and file")
        XCTAssertEqual(PanelRules.name([.subs]), "Sub sessions")
        XCTAssertEqual(PanelRules.name([.subs, .agents, .terminal]), "Sub sessions, subagents and terminal")
        XCTAssertEqual(PanelRules.name([.agents]), "Subagents")
        XCTAssertEqual(PanelRules.name([]), "")
    }

    func testAHeaderButtonClosesThePanelOnlyWhenItsOwnTabIsOnShow() {
        XCTAssertEqual(PanelRules.press(shown: nil, .subs), .show)
        XCTAssertEqual(PanelRules.press(shown: .terminal, .subs), .show)
        XCTAssertEqual(PanelRules.press(shown: .file, .terminal), .show)
        XCTAssertEqual(PanelRules.press(shown: .subs, .subs), .close)
        XCTAssertEqual(PanelRules.press(shown: .terminal, .terminal), .close)
    }

    func testThePanelOpensByItselfOnlyForAChatWithSubSessionsNothingSavedAndRoomBesideTheChat() {
        XCTAssertTrue(PanelRules.opensByDefault(saved: false, offered: true, mode: .side))
        XCTAssertFalse(PanelRules.opensByDefault(saved: true, offered: true, mode: .side))
        XCTAssertFalse(PanelRules.opensByDefault(saved: false, offered: false, mode: .side))
        XCTAssertFalse(PanelRules.opensByDefault(saved: false, offered: true, mode: .over))
        XCTAssertFalse(PanelRules.opensByDefault(saved: false, offered: true, mode: PanelRules.mode(PanelRules.overBelow - 1)))
        XCTAssertTrue(PanelRules.opensByDefault(saved: false, offered: true, mode: PanelRules.mode(PanelRules.overBelow)))
    }

    func testTheArrowsMoveBetweenTabsAndWrapAndHomeAndEndGoToTheEnds() {
        let tabs: [PanelKind] = [.terminal, .file]
        XCTAssertEqual(PanelRules.tab(byKey: .right, from: .terminal, in: tabs), .file)
        XCTAssertEqual(PanelRules.tab(byKey: .right, from: .file, in: tabs), .terminal)
        XCTAssertEqual(PanelRules.tab(byKey: .left, from: .terminal, in: tabs), .file)
        XCTAssertEqual(PanelRules.tab(byKey: .home, from: .file, in: tabs), .terminal)
        XCTAssertEqual(PanelRules.tab(byKey: .end, from: .terminal, in: tabs), .file)
        XCTAssertNil(PanelRules.tab(byKey: .right, from: .subs, in: tabs))
        let four: [PanelKind] = [.subs, .agents, .terminal, .file]
        XCTAssertEqual(four.map { PanelRules.tab(byKey: .right, from: $0, in: four) }, [.agents, .terminal, .file, .subs])
        XCTAssertEqual(PanelRules.tab(byKey: .left, from: .terminal, in: four), .agents)
    }

    func testClosingTheFileGoesBackToTheTerminalThenSubSessionsAndElseClosesThePanel() {
        XCTAssertEqual(PanelRules.backFromFile(in: [.subs, .terminal, .file]), .terminal)
        XCTAssertEqual(PanelRules.backFromFile(in: [.subs, .file]), .subs)
        XCTAssertEqual(PanelRules.backFromFile(in: [.agents, .file]), .agents)
        XCTAssertNil(PanelRules.backFromFile(in: [.file]))
    }
}
