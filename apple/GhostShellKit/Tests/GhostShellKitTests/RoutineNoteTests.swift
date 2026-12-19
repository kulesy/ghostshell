import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class RoutineNoteTests: XCTestCase {
    private func note(_ text: String, life: Duration) -> RoutineNote {
        var made = RoutineNote(text: text)
        made.life = life
        return made
    }

    private func wait(until done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testANoteLastsSixSecondsAndOneWithOpenTen() {
        XCTAssertEqual(RoutineNote(text: "Saved").life, .seconds(6))
        XCTAssertEqual(RoutineNote(text: "Started", open: "s1").life, .seconds(10))
        XCTAssertEqual(RoutineNote(text: "No", isProblem: true).life, .seconds(6))
    }

    func testANoteClearsOnceAfterItsLife() async {
        let store = RoutinesStore()
        store.say(note("Saved", life: .milliseconds(50)))
        XCTAssertEqual(store.note?.text, "Saved")
        await wait { store.note == nil }
        XCTAssertNil(store.note, "The store takes the note away without a screen to do it")
    }

    func testTheSidebarNoteClearsAfterItsLifeAndLeavesTheScreenNote() async {
        let store = RoutinesStore()
        store.say(note("Saved", life: .seconds(60)))
        store.sayOnSidebar(note("Moved", life: .milliseconds(50)))
        await wait { store.sidebarNote == nil }
        XCTAssertNil(store.sidebarNote)
        XCTAssertEqual(store.note?.text, "Saved")
        store.dismissNote()
    }

    func testANewNoteStartsItsOwnWaitAndTheOldTimerNeverClearsIt() async {
        let store = RoutinesStore()
        store.say(note("First", life: .milliseconds(50)))
        let second = note("Second", life: .seconds(60))
        store.say(second)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.note?.id, second.id, "The first note's time is over and it must not take the second away")

        let third = note("Third", life: .milliseconds(50))
        store.say(third)
        await wait { store.note == nil }
        XCTAssertNil(store.note, "The third note runs its own time, not the second's 60 seconds")
        store.stop()
    }

    func testTheSidebarKeepsItsOwnNoteWhenItIsReplaced() async {
        let store = RoutinesStore()
        store.sayOnSidebar(note("First", life: .milliseconds(50)))
        let second = note("Second", life: .seconds(60))
        store.sayOnSidebar(second)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.sidebarNote?.id, second.id)
        store.dismissSidebarNote()
        XCTAssertNil(store.sidebarNote)
    }

    func testStoppingTheStoreTakesBothNotesAway() {
        let store = RoutinesStore()
        store.say(RoutineNote(text: "Saved"))
        store.sayOnSidebar(RoutineNote(text: "Moved"))
        store.stop()
        XCTAssertNil(store.note)
        XCTAssertNil(store.sidebarNote)
    }
}
