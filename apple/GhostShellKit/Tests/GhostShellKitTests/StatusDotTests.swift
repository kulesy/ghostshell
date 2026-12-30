import XCTest
@testable import GhostShellScreens

final class StatusDotTests: XCTestCase {
    func testTheRunningDotBreathesAsThePagesDoes() {
        let rest = StatusDot.breath(at: 0)
        XCTAssertEqual(rest.blur, 0.125, accuracy: 0.001)
        XCTAssertEqual(rest.strength, 0.2, accuracy: 0.001)
        // Halfway through the 1.8 second breath: the widest, brightest glow.
        let full = StatusDot.breath(at: 0.9)
        XCTAssertEqual(full.blur, 0.5, accuracy: 0.001)
        XCTAssertEqual(full.strength, 0.6, accuracy: 0.001)
        // The page eases in and out, so a quarter of the way out it has grown by about 13%, where a linear breath would be at 25%.
        XCTAssertEqual(StatusDot.breath(at: 0.225).blur, 0.173, accuracy: 0.002)
        // Out and back take the same curve, so a quarter in matches three quarters in.
        XCTAssertEqual(StatusDot.breath(at: 0.45).blur, StatusDot.breath(at: 1.35).blur, accuracy: 0.001)
        XCTAssertEqual(StatusDot.breath(at: 1.8).blur, 0.125, accuracy: 0.001)
    }
}
