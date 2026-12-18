import XCTest
@testable import GhostShellScreens

@MainActor
final class ChatFadeTests: XCTestCase {
    private let rem = GhostMetrics.current.rem

    func testNoFadeAtTheEnd() {
        XCTAssertEqual(ChatThreadView.fadeDepth(gap: 0, height: 800), 0)
        XCTAssertEqual(ChatThreadView.fadeDepth(gap: -12, height: 800), 0)
    }

    func testFullDepthIsTwelvePercentUpTo2Point5Rem() {
        XCTAssertEqual(ChatThreadView.fadeDepth(gap: 6 * rem, height: 800), (2.5 * rem).rounded())
        XCTAssertEqual(ChatThreadView.fadeDepth(gap: 1000, height: 200), 24)
    }

    func testBuildsUpOverSixRem() {
        XCTAssertEqual(ChatThreadView.fadeDepth(gap: 3 * rem, height: 800), (1.25 * rem).rounded())
        // Ease-in-out starts slower than a straight line.
        XCTAssertLessThan(ChatThreadView.fadeDepth(gap: rem, height: 800), 2.5 * rem / 6)
    }
}
