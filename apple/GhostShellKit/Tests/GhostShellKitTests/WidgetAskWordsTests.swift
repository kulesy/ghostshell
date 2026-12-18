import XCTest
@testable import GhostShellKit

final class WidgetAskWordsTests: XCTestCase {
    func testAMessageRequestIsAnnouncedWithTheWordsOnThePage() {
        XCTAssertEqual(WidgetAskWords.note(link: false), "A widget wants to send a message. Choose Send or Cancel.")
    }

    func testALinkRequestIsAnnouncedWithTheWordsOnThePage() {
        XCTAssertEqual(WidgetAskWords.note(link: true), "A widget wants to open a link. Choose Open link or Cancel.")
    }
}
