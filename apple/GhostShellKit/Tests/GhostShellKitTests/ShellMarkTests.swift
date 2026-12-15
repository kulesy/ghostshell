import XCTest
@testable import GhostShellScreens

final class ShellMarkTests: XCTestCase {
    func testTheEmptyPanesMarkFollowsThePagesKeyframes() {
        XCTAssertEqual(ShellPose.emblem(at: 0), .emblem)
        // 8% of the 12 second turn: the plates are open and the light is on.
        let open = ShellPose.emblem(at: 0.96)
        XCTAssertEqual(open.open, 1, accuracy: 0.001)
        XCTAssertEqual(open.core, 1, accuracy: 0.001)
        XCTAssertEqual(open.glow, 1, accuracy: 0.001)
        XCTAssertTrue(open.turn > 0 && open.turn < 180)
        XCTAssertEqual(ShellPose.emblem(at: 3).lift, 1, accuracy: 0.001)
        // Shut again, half a turn on, which looks the same as at rest.
        let shut = ShellPose.emblem(at: 6)
        XCTAssertEqual(shut.turn, 180, accuracy: 0.001)
        XCTAssertEqual(shut.open, 0, accuracy: 0.001)
        XCTAssertEqual(shut.glow, 0.35, accuracy: 0.001)
    }
}
