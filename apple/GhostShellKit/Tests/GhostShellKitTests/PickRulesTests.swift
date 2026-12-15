import XCTest
@testable import GhostShellKit

final class PickRulesTests: XCTestCase {
    private let order = ["a", "b", "c", "d", "e", "f"]
    private func sorted(_ state: PickState) -> [String] { PickRules.inOrder(state, order) }
    private func anchored(_ id: String) -> PickState { PickState(ids: [], base: [], anchor: id) }

    func testShiftClickPicksFromTheAnchorDownOrUpToTheRowClickedAndKeepsTheAnchor() {
        let down = PickRules.extend(anchored("b"), order, "e")
        XCTAssertEqual(sorted(down), ["b", "c", "d", "e"])
        XCTAssertEqual(down.anchor, "b")
        let up = PickRules.extend(anchored("e"), order, "b")
        XCTAssertEqual(sorted(up), ["b", "c", "d", "e"])
        XCTAssertEqual(up.anchor, "e")
        XCTAssertEqual(sorted(PickRules.extend(anchored("c"), order, "c")), ["c"])
    }

    func testRepeatedShiftClicksPivotRoundTheAnchor() {
        var state = anchored("c")
        state = PickRules.extend(state, order, "f")
        XCTAssertEqual(sorted(state), ["c", "d", "e", "f"])
        state = PickRules.extend(state, order, "d")
        XCTAssertEqual(sorted(state), ["c", "d"])
        state = PickRules.extend(state, order, "a")
        XCTAssertEqual(sorted(state), ["a", "b", "c"])
        XCTAssertEqual(state.anchor, "c")
    }

    func testRowsPickedWithCmdBeforeTheAnchorWasSetStayThroughEveryShiftClick() {
        var state = PickRules.toggle(PickRules.toggle(.none, "a"), "d")
        state = PickRules.extend(state, order, "f")
        XCTAssertEqual(sorted(state), ["a", "d", "e", "f"])
        state = PickRules.extend(state, order, "c")
        XCTAssertEqual(sorted(state), ["a", "c", "d"])
        state = PickRules.extend(state, order, "d")
        XCTAssertEqual(sorted(state), ["a", "d"])
    }

    func testCmdClickPicksARowAndMovesTheAnchorAndOnAPickedRowLetsItGoAndStillMovesTheAnchor() {
        let on = PickRules.toggle(PickRules.toggle(.none, "b"), "d")
        XCTAssertEqual(sorted(on), ["b", "d"])
        XCTAssertEqual(on.anchor, "d")
        let off = PickRules.toggle(on, "b")
        XCTAssertEqual(sorted(off), ["d"])
        XCTAssertEqual(off.anchor, "b")
        XCTAssertEqual(off.base, off.ids)
        XCTAssertEqual(sorted(PickRules.extend(off, order, "c")), ["b", "c", "d"])
        XCTAssertEqual(sorted(PickRules.extend(off, order, "b")), ["b", "d"])
    }

    func testShiftClickWithNoAnchorOrOneThatIsNotDrawnPicksJustTheClickedRow() {
        XCTAssertEqual(PickRules.extend(.none, order, "c"), PickState(ids: ["c"], base: ["c"], anchor: "c"))
        let stale = PickState(ids: ["a", "x"], base: ["a"], anchor: "x")
        XCTAssertEqual(PickRules.extend(stale, order, "d"), PickState(ids: ["d"], base: ["d"], anchor: "d"))
        let state = anchored("b")
        XCTAssertEqual(PickRules.extend(state, order, "gone"), state)
    }

    func testTheRowMenusSelectPicksThatRowAloneAndAnchorsOnIt() {
        XCTAssertEqual(PickRules.only("c"), PickState(ids: ["c"], base: ["c"], anchor: "c"))
    }

    func testShiftDownAndUpMoveTheFocusAndPickFromTheAnchorToIt() throws {
        var go = try XCTUnwrap(PickRules.step(anchored("b"), order, from: "b", down: true))
        XCTAssertEqual(go.to, "c")
        XCTAssertEqual(sorted(go.state), ["b", "c"])
        go = try XCTUnwrap(PickRules.step(go.state, order, from: "c", down: true))
        XCTAssertEqual(sorted(go.state), ["b", "c", "d"])
        go = try XCTUnwrap(PickRules.step(go.state, order, from: "d", down: false))
        XCTAssertEqual(go.to, "c")
        XCTAssertEqual(sorted(go.state), ["b", "c"])
        go = try XCTUnwrap(PickRules.step(go.state, order, from: "c", down: false))
        go = try XCTUnwrap(PickRules.step(go.state, order, from: go.to, down: false))
        XCTAssertEqual(go.to, "a")
        XCTAssertEqual(sorted(go.state), ["a", "b"])
    }

    func testShiftArrowWithNoAnchorMakesTheFocusedRowTheAnchor() throws {
        let go = try XCTUnwrap(PickRules.step(.none, order, from: "c", down: true))
        XCTAssertEqual(go.to, "d")
        XCTAssertEqual(sorted(go.state), ["c", "d"])
        XCTAssertEqual(go.state.anchor, "c")
        let up = try XCTUnwrap(PickRules.step(.none, order, from: "c", down: false))
        XCTAssertEqual(sorted(up.state), ["b", "c"])
    }

    func testShiftArrowKeepsRowsPickedWithCmdAndTakesAFocusPlainArrowsMovedAsTheAnchor() throws {
        let cmd = try XCTUnwrap(PickRules.step(PickRules.toggle(PickRules.toggle(.none, "a"), "c"), order, from: "c", down: true))
        XCTAssertEqual(sorted(cmd.state), ["a", "c", "d"])
        let moved = try XCTUnwrap(PickRules.step(anchored("a"), order, from: "d", down: true))
        XCTAssertEqual(sorted(moved.state), ["d", "e"])
        XCTAssertEqual(moved.state.anchor, "d")
        let off = try XCTUnwrap(PickRules.step(PickRules.toggle(.none, "a"), order, from: "d", down: true))
        XCTAssertEqual(sorted(off.state), ["a", "d", "e"])
        let stale = try XCTUnwrap(PickRules.step(PickState(ids: ["a", "c"], base: ["a"], anchor: "gone"), order, from: "e", down: false))
        XCTAssertEqual(sorted(stale.state), ["a", "c", "d", "e"])
        XCTAssertEqual(stale.state.anchor, "e")
    }

    func testShiftArrowFromInsideTheRangeKeepsTheAnchorSoTheRangeShrinksBackToIt() throws {
        let range = PickRules.extend(anchored("b"), order, "e")
        let go = try XCTUnwrap(PickRules.step(range, order, from: "d", down: false))
        XCTAssertEqual(sorted(go.state), ["b", "c"])
        XCTAssertEqual(go.state.anchor, "b")
    }

    func testShiftArrowStopsAtTheEndsAndDoesNothingFromARowThatIsNotDrawn() {
        XCTAssertNil(PickRules.step(.none, order, from: "f", down: true))
        XCTAssertNil(PickRules.step(.none, order, from: "a", down: false))
        XCTAssertNil(PickRules.step(.none, order, from: "gone", down: true))
        XCTAssertNil(PickRules.step(.none, [], from: "c", down: true))
    }

    func testPruningDropsPickedRowsThatAreNotDrawnAndTheAnchorIfItIsNot() {
        let state = PickState(ids: ["a", "c", "x"], base: ["a", "x"], anchor: "x")
        XCTAssertEqual(PickRules.prune(state, order), PickState(ids: ["a", "c"], base: ["a"], anchor: nil))
        XCTAssertEqual(PickRules.prune(PickState(ids: ["x"], base: [], anchor: "b"), order), PickState(ids: [], base: [], anchor: "b"))
        XCTAssertEqual(PickRules.prune(PickRules.extend(anchored("b"), order, "d"), ["a", "e", "f"]).ids, [])
    }

    func testPickedRowsComeInScreenOrder() {
        XCTAssertEqual(PickRules.inOrder(PickRules.toggle(PickRules.toggle(PickRules.toggle(.none, "e"), "b"), "x"), order), ["b", "e"])
    }

    // MARK: Walk

    func testAltDownAndUpStepToTheNextAndPreviousRowAndStopAtTheEnds() {
        XCTAssertEqual(WalkRules.nextStop(count: 5, at: 2, down: true), 3)
        XCTAssertEqual(WalkRules.nextStop(count: 5, at: 2, down: false), 1)
        XCTAssertNil(WalkRules.nextStop(count: 5, at: 4, down: true))
        XCTAssertNil(WalkRules.nextStop(count: 5, at: 0, down: false))
        XCTAssertEqual(WalkRules.nextStop(count: 5, at: nil, down: true), 0, "no session open starts at the first row")
        XCTAssertEqual(WalkRules.nextStop(count: 5, at: nil, down: false), 0)
        XCTAssertNil(WalkRules.nextStop(count: 0, at: nil, down: true))
    }

    func testFlipWalksTheDrawnRowsFromTheOpenSession() {
        XCTAssertEqual(WalkRules.flip(order, from: "c", down: true), "d")
        XCTAssertEqual(WalkRules.flip(order, from: "c", down: false), "b")
        XCTAssertNil(WalkRules.flip(order, from: "f", down: true))
        XCTAssertEqual(WalkRules.flip(order, from: "gone", down: true), "a", "an open session that is not drawn starts at the first row")
        XCTAssertEqual(WalkRules.flip(order, from: nil, down: false), "a")
    }

    func testTheListKeepsTheArrowsHomeEndAndEnterWhileTheBoxHoldsAWalk() {
        for key in [WalkRules.Key.up, .down, .left, .right, .home, .end, .enter] { XCTAssertTrue(WalkRules.isWalkKey(key, [], composing: false), "\(key)") }
        XCTAssertFalse(WalkRules.isWalkKey(.other, [], composing: false))
        XCTAssertFalse(WalkRules.isWalkKey(.a, [], composing: false), "a letter is typing")
    }

    func testShiftKeepsOnlyTheUpAndDownArrowsAndCmdOnlyA() {
        XCTAssertTrue(WalkRules.isWalkKey(.up, .shift, composing: false))
        XCTAssertTrue(WalkRules.isWalkKey(.down, .shift, composing: false))
        XCTAssertFalse(WalkRules.isWalkKey(.left, .shift, composing: false))
        XCTAssertFalse(WalkRules.isWalkKey(.enter, .shift, composing: false), "Shift+Enter is a new line")
        XCTAssertTrue(WalkRules.isWalkKey(.a, .command, composing: false))
        XCTAssertFalse(WalkRules.isWalkKey(.a, [.command, .shift], composing: false))
        XCTAssertFalse(WalkRules.isWalkKey(.up, .command, composing: false))
    }

    func testOptionControlAndAnUnfinishedCompositionEndTheWalk() {
        for mods in [WalkRules.Mods.option, .control, [.command, .option], [.control, .shift]] { XCTAssertFalse(WalkRules.isWalkKey(.down, mods, composing: false)) }
        XCTAssertFalse(WalkRules.isWalkKey(.down, [], composing: true))
        XCTAssertFalse(WalkRules.isWalkKey(.a, .command, composing: true))
    }

    func testAnArrowLandsOnTheNextStopTheOneBeforeTheFirstOrTheLast() {
        XCTAssertEqual(WalkRules.landing(count: 5, at: 2, key: .down, start: 0), 3)
        XCTAssertEqual(WalkRules.landing(count: 5, at: 2, key: .up, start: 0), 1)
        XCTAssertEqual(WalkRules.landing(count: 5, at: 2, key: .home, start: 0), 0)
        XCTAssertEqual(WalkRules.landing(count: 5, at: 2, key: .end, start: 0), 4)
        XCTAssertNil(WalkRules.landing(count: 5, at: 4, key: .down, start: 0))
        XCTAssertNil(WalkRules.landing(count: 5, at: 0, key: .up, start: 0))
        XCTAssertNil(WalkRules.landing(count: 5, at: 2, key: .left, start: 0))
        XCTAssertNil(WalkRules.landing(count: 0, at: nil, key: .down, start: 0))
    }

    func testWithNoStopFocusedUpAndDownLandOnTheStartAndNothingElseMoves() {
        XCTAssertEqual(WalkRules.landing(count: 5, at: nil, key: .down, start: 3), 3)
        XCTAssertEqual(WalkRules.landing(count: 5, at: nil, key: .up, start: 3), 3)
        XCTAssertNil(WalkRules.landing(count: 5, at: nil, key: .home, start: 3))
        XCTAssertNil(WalkRules.landing(count: 5, at: nil, key: .right, start: 3))
    }

    private func row(_ id: String = "r", fold: Bool? = nil, owner: String? = nil, first: String? = nil, routineHead: String? = nil, section: String? = nil) -> WalkStop {
        stop(.session, id, fold: fold, owner: owner, first: first, routineHead: routineHead, section: section)
    }

    private func stop(_ kind: WalkStop.Kind, _ id: String, fold: Bool? = nil, owner: String? = nil, first: String? = nil, routineHead: String? = nil, section: String? = nil) -> WalkStop {
        WalkStop(kind: kind, id: id, fold: fold, owner: owner, firstNested: first, routineHead: routineHead, section: section)
    }

    func testLeftFoldsAnOpenFoldAndRightOpensAFoldedOne() {
        XCTAssertEqual(WalkRules.sideMove(row(fold: true), opening: false), .toggle)
        XCTAssertEqual(WalkRules.sideMove(row(fold: false), opening: true), .toggle)
        XCTAssertEqual(WalkRules.sideMove(stop(.heading, "g", fold: true), opening: false), .toggle, "a heading folds its section")
    }

    func testANestedRowGoesLeftToItsOwnerAndAnOpenFamilyGoesRightToItsFirstRow() {
        XCTAssertEqual(WalkRules.sideMove(row("k", owner: "session:p", section: "heading:g"), opening: false), .goTo("session:p"))
        XCTAssertEqual(WalkRules.sideMove(row("p", fold: true, first: "session:k"), opening: true), .goTo("session:k"))
        XCTAssertEqual(WalkRules.sideMove(row("p", fold: false, owner: "session:o"), opening: false), .goTo("session:o"), "a folded nested family goes to its owner")
    }

    func testARowGoesLeftToItsRoutineHeadingAndOtherwiseToItsSection() {
        XCTAssertEqual(WalkRules.sideMove(row("r", routineHead: "heading:routine-heading:x", section: "heading:routines"), opening: false), .goTo("heading:routine-heading:x"))
        XCTAssertEqual(WalkRules.sideMove(row("s", section: "heading:g"), opening: false), .goTo("heading:g"))
        XCTAssertEqual(WalkRules.sideMove(stop(.heading, "routine-heading:x", fold: false, section: "heading:routines"), opening: false), .goTo("heading:routines"), "a closed routine heading goes up to its section")
    }

    func testASectionHeadingAndARowWithNowhereToGoDoNothing() {
        XCTAssertNil(WalkRules.sideMove(stop(.heading, "g", fold: false, section: nil), opening: false))
        XCTAssertNil(WalkRules.sideMove(stop(.heading, "g", fold: true), opening: true), "an open heading has no row to go right to")
        XCTAssertNil(WalkRules.sideMove(row("s"), opening: true))
        XCTAssertNil(WalkRules.sideMove(row("s", owner: "session:p"), opening: true))
        XCTAssertNil(WalkRules.sideMove(stop(.heading, "g", section: "heading:g"), opening: false), "a stop is never sent to itself")
    }

    func testAStopKeyNamesItsKindSoARowAndAHeadingNeverShareOne() {
        XCTAssertEqual(row("x").key, "session:x")
        XCTAssertNotEqual(stop(.heading, "x").key, row("x").key)
        XCTAssertEqual(WalkStop.key(.idle, "r"), "idle:r")
    }

    // MARK: Cmd+A

    func testCmdAArchivesFromTheListAndFromAnyViewOfTheMainWindowOutsideText() {
        for walking in [false, true] {
            XCTAssertTrue(WalkRules.archivesOnCmdA(.list, walking: walking))
            XCTAssertTrue(WalkRules.archivesOnCmdA(.outside, walking: walking), "the page archives with the focus on a button, the window or the transcript")
        }
    }

    func testCmdAInATextFieldIsSelectAllUnlessAWalkIsOn() {
        XCTAssertFalse(WalkRules.archivesOnCmdA(.field, walking: false))
        XCTAssertTrue(WalkRules.archivesOnCmdA(.field, walking: true))
    }

    func testCmdANeverArchivesFromAFocusThatCannotBeTold() {
        XCTAssertFalse(WalkRules.archivesOnCmdA(.away, walking: false))
        XCTAssertFalse(WalkRules.archivesOnCmdA(.away, walking: true), "no window, another window or no responder keeps Select All even right after a walk")
    }

    private let listed: (String) -> Bool = { ["a", "b", "c"].contains($0) }
    private func target(_ facts: WalkRules.Facts) -> WalkRules.Archive { WalkRules.archiveTarget(facts) }

    func testWithNothingPickedTheKeyArchivesTheRingedRowAheadOfTheOpenSession() {
        XCTAssertEqual(target(.init(ringed: "a", listed: listed)), .one("a"))
        XCTAssertEqual(target(.init(ringed: "a", current: "b", listed: listed)), .one("a"))
        XCTAssertEqual(target(.init(current: "b", listed: listed)), .one("b"))
    }

    func testARowOrSessionThatIsNotListedOrNothingOpenLeavesTheKey() {
        XCTAssertEqual(target(.init(current: "gone", listed: listed)), .leave)
        XCTAssertEqual(target(.init(ringed: "gone", current: "b", listed: listed)), .leave)
        XCTAssertEqual(target(.init(listed: listed)), .leave)
    }

    func testARowMenuNamesItsOwnRowAndAMenuWithNoRowTakesTheKeyForNothing() {
        XCTAssertEqual(target(.init(menu: .init(session: "c"), ringed: "a", current: "b", listed: listed)), .one("c"))
        XCTAssertEqual(target(.init(menu: .init(session: nil), ringed: "a", current: "b", listed: listed)), .take)
        XCTAssertEqual(target(.init(menu: .init(session: "gone"), current: "b", listed: listed)), .take)
    }

    func testADialogOrAFormInTheListKeepsTheKeyWhateverElseCouldBeArchived() {
        XCTAssertEqual(target(.init(form: true, ringed: "a", current: "b", listed: listed)), .leave)
        XCTAssertEqual(target(.init(modal: true, menu: .init(session: "c"), form: true, ringed: "a", current: "b", listed: listed)), .leave)
    }

    func testARingOnAHeaderOrAButtonTakesTheKeyAndArchivesNothing() {
        XCTAssertEqual(target(.init(ringedOther: true, current: "b", listed: listed)), .take)
        XCTAssertEqual(target(.init(ringedOther: true, current: "c", picked: ["a", "b"], listed: listed)), .take)
        XCTAssertEqual(target(.init(menu: .init(session: "c"), ringedOther: true, current: "b", listed: listed)), .one("c"))
        XCTAssertEqual(target(.init(form: true, ringedOther: true, current: "b", listed: listed)), .leave)
    }

    func testPickedRowsArchiveTogetherAndOnePickedRowArchivesAsAnOrdinaryOne() {
        XCTAssertEqual(target(.init(ringed: "b", current: "b", picked: ["a", "c"], listed: listed)), .many(["a", "c"]))
        XCTAssertEqual(target(.init(ringed: "a", current: "b", picked: ["c"], listed: listed)), .one("c"))
    }

    func testAPickedRowThatIsNotListedIsDroppedAndNoneLeftLeavesTheRingAndTheOpenSessionInCharge() {
        XCTAssertEqual(target(.init(picked: ["a", "gone", "c"], listed: listed)), .many(["a", "c"]))
        XCTAssertEqual(target(.init(picked: ["gone", "c"], listed: listed)), .one("c"))
        XCTAssertEqual(target(.init(ringed: "a", current: "b", picked: ["gone"], listed: listed)), .one("a"))
        XCTAssertEqual(target(.init(current: "b", picked: [], listed: listed)), .one("b"))
    }

    func testTheMenuOfAPickedRowArchivesTheWholeSelectionAndAnyOtherRowItsOwnRow() {
        XCTAssertEqual(target(.init(menu: .init(session: "a"), current: "c", picked: ["a", "b"], listed: listed)), .many(["a", "b"]))
        XCTAssertEqual(target(.init(menu: .init(session: "a"), current: "c", picked: ["a"], listed: listed)), .one("a"))
        XCTAssertEqual(target(.init(menu: .init(session: "c"), picked: ["a", "b"], listed: listed)), .one("c"))
        XCTAssertEqual(target(.init(menu: .init(session: nil), picked: ["a", "b"], listed: listed)), .take)
    }

    func testAPlainClickMakesTheRowTheAnchorAndEndsThePick() {
        let picked = PickRules.toggle(PickRules.toggle(PickState.none, "b"), "d")
        XCTAssertEqual(PickRules.anchorAt(picked, "e"), PickState(ids: [], base: [], anchor: "e"))
        let anchor = anchored("e")
        XCTAssertEqual(PickRules.anchorAt(anchor, "e"), anchor)
        XCTAssertEqual(sorted(PickRules.extend(PickRules.anchorAt(picked, "b"), order, "d")), ["b", "c", "d"], "a Shift click after a plain click ranges from that row")
    }

    func testCmdThenShiftClickPicksTheRangeFromTheCmdClickedRowOnTopOfThePick() {
        var state = PickRules.toggle(PickState.none, "a")
        state = PickRules.toggle(state, "c")
        state = PickRules.extend(state, order, "e")
        XCTAssertEqual(sorted(state), ["a", "c", "d", "e"])
    }
}
