import XCTest
@testable import GhostShellKit

final class BangRulesTests: XCTestCase {
    func testATextStartingWithABangIsACommandWithATerminal() {
        XCTAssertEqual(BangRules.command(in: "!ls -la", terminal: true, draft: false), "ls -la")
        XCTAssertEqual(BangRules.command(in: "!  git status \n", terminal: true, draft: false), "git status")
        XCTAssertEqual(BangRules.command(in: "!", terminal: true, draft: false), "")
    }

    func testOtherTextIsNotACommand() {
        XCTAssertNil(BangRules.command(in: "ls", terminal: true, draft: false))
        XCTAssertNil(BangRules.command(in: " !ls", terminal: true, draft: false))
        XCTAssertNil(BangRules.command(in: "", terminal: true, draft: false))
    }

    func testNoTerminalOrANewSessionNeverRunsACommand() {
        XCTAssertNil(BangRules.command(in: "!ls", terminal: false, draft: false))
        XCTAssertNil(BangRules.command(in: "!ls", terminal: true, draft: true))
    }

    func testLeavingDropsTheBangAndTheSpacesAfterIt() {
        XCTAssertEqual(BangRules.leave("!  ls -la"), "ls -la")
        XCTAssertEqual(BangRules.leave("!"), "")
        XCTAssertEqual(BangRules.leave("hello !"), "hello !")
        XCTAssertEqual(BangRules.leave("plain"), "plain")
    }
}
