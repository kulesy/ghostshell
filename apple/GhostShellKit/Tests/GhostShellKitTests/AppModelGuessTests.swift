import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class AppModelGuessTests: XCTestCase {
    private struct Failure: Error {}

    private func model() -> AppModel { AppModel(store: MemoryTokenStore(), defaults: UserDefaults(suiteName: "AppModelGuessTests")!) }

    func testARefusedGuessComesBackOnlyWhileNothingNewerHasBeenDrawn() {
        let app = model()
        let before = SessionIndex(started: [SessionRow(id: "a")])
        XCTAssertTrue(app.restore(before, ifStill: app.show(guess: SessionIndex())))
        XCTAssertEqual(app.index, before)
        let stale = app.show(guess: SessionIndex())
        _ = app.show(guess: SessionIndex(started: [SessionRow(id: "z")]))
        XCTAssertFalse(app.restore(before, ifStill: stale))
        XCTAssertEqual(app.index?.started.map(\.id), ["z"])
    }

    func testWritesAreCountedAndTheCountComesDownOnAThrowAndACancel() async {
        let app = model()
        do { try await app.writing { () async throws -> Void in throw Failure() } } catch {}
        XCTAssertEqual(app.writes, 0)
        await app.writing {
            XCTAssertEqual(app.writes, 1)
            await app.writing { XCTAssertEqual(app.writes, 2) }
            XCTAssertEqual(app.writes, 1)
        }
        let slow = Task { try await app.writing { try await Task.sleep(for: .seconds(30)) } }
        slow.cancel()
        _ = try? await slow.value
        XCTAssertEqual(app.writes, 0)
    }
}
