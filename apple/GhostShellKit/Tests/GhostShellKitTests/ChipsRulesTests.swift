import XCTest
@testable import GhostShellKit

// Ported from test/chips-rules.test.mjs.
final class ChipsRulesTests: XCTestCase {
    private func chip(_ id: String, _ session: String, _ at: Double?, gone: Bool = false) -> ChipRecord {
        ChipRecord(toolUseId: id, sessionId: session, at: at.map { Date(timeIntervalSince1970: $0 / 1000) }, makerTitle: gone ? nil : "Chat \(session)", makerGone: gone)
    }

    func testChipsGroupByMakerNewestGroupFirstAndEachGroupNewestFirst() {
        let groups = groupChips([chip("a", "one", 100), chip("b", "two", 300), chip("c", "one", 200), chip("d", "three", 50)])
        XCTAssertEqual(groups.map { [$0.sessionID ?? "", $0.chips.map(\.toolUseId).joined(separator: ",")] }, [["two", "b"], ["one", "c,a"], ["three", "d"]])
        XCTAssertEqual(groups[1].title, "Chat one")
    }

    func testTheChipsOfGoneChatsStandTogetherWithNoSessionToOpen() {
        let groups = groupChips([chip("a", "one", 100), chip("g1", "x", 500, gone: true), chip("g2", "y", 200, gone: true)])
        XCTAssertEqual(groups.map(\.title), [goneChatWords, "Chat one"])
        XCTAssertEqual(groups.map(\.gone), [true, false])
        XCTAssertNil(groups[0].sessionID)
        XCTAssertEqual(groups[0].chips.map(\.toolUseId), ["g1", "g2"])
    }

    func testAChipWithNoTimeSortsLastAndAMakerWithNoTitleIsUntitled() {
        let groups = groupChips([ChipRecord(toolUseId: "a", sessionId: "one"), chip("b", "two", 10)])
        XCTAssertEqual(groups.map(\.sessionID), ["two", "one"])
        XCTAssertEqual(groups[1].title, "Untitled")
    }

    func testTheAgeIsInAFewWords() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        func ago(_ seconds: Double) -> String { chipAgeWords(now.addingTimeInterval(-seconds), now: now) }
        XCTAssertEqual([ago(5), ago(12 * 60), ago(5 * 3600), ago(86_400), ago(55 * 86_400), ago(200 * 86_400)], ["just now", "12 min ago", "5 h ago", "1 day ago", "55 days ago", "6 months ago"])
        XCTAssertEqual(chipAgeWords(nil, now: now), "")
    }

    func testTheCountAndTheSupportComeFromTheIndex() throws {
        func index(_ json: String) throws -> SessionIndex { try JSONDecoder().decode(SessionIndex.self, from: Data(json.utf8)) }
        XCTAssertEqual(try index(#"{"chipCount":4,"features":{"chips":true}}"#).chipCount, 4)
        XCTAssertEqual(try index(#"{"chipCount":-1}"#).chipCount, 0)
        XCTAssertEqual(try index("{}").chipCount, 0)
        XCTAssertEqual(try index(#"{"features":{"chips":true}}"#).features?.chips, true)
        XCTAssertEqual(try index(#"{"features":{}}"#).features?.chips, false)
        XCTAssertEqual([chipCountWords(1), chipCountWords(68)], ["1 chip waiting", "68 chips waiting"])
    }

    func testAPlaceAChipOpensNamesItsChatNotThisSession() {
        XCTAssertEqual(chipOpensWords("Opens under this session, in Work"), "Opens under its chat, in Work")
        XCTAssertEqual(chipOpensWords("Opens in Work"), "Opens in Work")
        XCTAssertEqual(chipOpensWords(nil), "")
    }
}
