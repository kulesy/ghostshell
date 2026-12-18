import XCTest
@testable import GhostShellKit

/// Ported from test/widget-wait.test.mjs, with the same calls and phrases.
final class WidgetWaitTests: XCTestCase {
    private let widget = "mcp__capcom__show_widget"

    private func call(_ id: String, _ loading: [String] = [], _ name: String? = nil) -> ChatWork.Tool {
        ChatWork.Tool(id: id, name: name ?? widget, loading: loading)
    }

    private func look(_ held: WidgetWait.Hold?, _ tools: [ChatWork.Tool], rows: [String] = [], now: Double = 1000) -> WidgetWait.Hold? {
        WidgetWait.nextHold(held: held, tools: tools, inThread: { rows.contains($0) }, now: now)
    }

    func testTheNewestWidgetCallIsHeldWithThePhrasesItHasSent() {
        XCTAssertEqual(look(nil, [call("a", ["Plotting the values"])]), WidgetWait.Hold(id: "a", loading: ["Plotting the values"], since: nil))
        XCTAssertEqual(look(nil, [call("a", ["One"]), call("b", ["Two", "Three"])]), WidgetWait.Hold(id: "b", loading: ["Two", "Three"], since: nil))
        XCTAssertEqual(look(nil, [call("a")]), WidgetWait.Hold(id: "a", loading: [], since: nil))
    }

    func testOnlyAShowWidgetCallIsHeldFromWhicheverServerItComesFrom() {
        for name in [widget, "mcp__visualize__show_widget", "mcp__0f8a1c2e-1111-4a2b-9c3d-123456789abc__show_widget"] {
            XCTAssertEqual(look(nil, [call("a", [], name)])?.id, "a", name)
        }
        for name in ["Bash", "show_widget", "mcp__capcom__show_widget_later", "mcp__capcom__widget_guide", "mcp__capcom__show_widgets", ""] {
            XCTAssertNil(look(nil, [call("a", ["One"], name)]), name)
        }
        XCTAssertEqual(look(nil, [call("a", [], "Bash"), call("b"), call("c", [], "Read")])?.id, "b")
    }

    func testNothingIsHeldWhenNothingIsLiveOrACallHasNoId() {
        XCTAssertNil(look(nil, []))
        XCTAssertNil(look(nil, [call("")]))
    }

    func testPhrasesThatAreNotTextAreLeftOutOfTheDecodedCall() throws {
        let tool = try JSONDecoder().decode(ChatWork.Tool.self, from: Data(#"{"id":"a","name":"x","loading":["One",7,null,"",["Two"],"Three"]}"#.utf8))
        XCTAssertEqual(tool.loading, ["One", "Three"])
        for loading in [#""Plotting""#, "7", #"{"0":"Plotting"}"#, "null"] {
            let none = try JSONDecoder().decode(ChatWork.Tool.self, from: Data(#"{"id":"a","name":"x","loading":\#(loading)}"#.utf8))
            XCTAssertEqual(none.loading, [], loading)
        }
    }

    func testACallWhoseRowIsAlreadyInTheThreadIsNotHeld() {
        XCTAssertNil(look(nil, [call("a", ["One"])], rows: ["a"]))
        XCTAssertEqual(look(nil, [call("a", ["One"]), call("b", ["Two"])], rows: ["b"]), WidgetWait.Hold(id: "a", loading: ["One"], since: nil))
    }

    func testACallThatHasLeftTheLiveListIsHeldUntilItsRowArrives() {
        let live = look(nil, [call("a", ["One", "Two"])])
        let gone = look(live, [], now: 2000)
        XCTAssertEqual(gone, WidgetWait.Hold(id: "a", loading: ["One", "Two"], since: 2000))
        XCTAssertEqual(look(gone, [], now: 3000), gone)
        XCTAssertNil(look(gone, [], rows: ["a"], now: 3000))
    }

    func testTheHoldLastsHoldMsFromTheFirstLookThatFoundTheCallGone() {
        var held = look(nil, [call("a", ["One"])], now: 0)
        held = look(held, [call("a", ["One"])], now: 30_000)
        XCTAssertNil(held?.since, "a call still live never counts down, however long it has been written")
        held = look(held, [], now: 30_500)
        XCTAssertEqual(held?.since, 30_500)
        for now in [31_000, 35_000, 30_500 + WidgetWait.holdMs - 1] {
            held = look(held, [], now: now)
            XCTAssertEqual(held?.since, 30_500, "held at \(now)")
        }
        XCTAssertNil(look(held, [], now: 30_500 + WidgetWait.holdMs))
        XCTAssertNil(look(held, [], now: 30_500 + WidgetWait.holdMs + 5000))
        XCTAssertNil(look(nil, [], now: 30_500 + WidgetWait.holdMs + 5000), "once dropped it stays dropped")
    }

    func testAHeldCallThatComesBackToTheLiveListStopsCountingDown() {
        let gone = look(look(nil, [call("a")], now: 0), [], now: 5000)
        XCTAssertEqual(gone?.since, 5000)
        XCTAssertNil(look(gone, [call("a")], now: 8000)?.since)
    }

    func testANewerWidgetCallTakesThePlaceOfAHeldOne() {
        let gone = look(look(nil, [call("a", ["Old"])]), [], now: 2000)
        XCTAssertEqual(look(gone, [call("b", ["New"])], now: 3000), WidgetWait.Hold(id: "b", loading: ["New"], since: nil))
        XCTAssertEqual(look(look(nil, [call("b", ["New"])], now: 3000), [], rows: ["a"], now: 4000)?.id, "b", "a row for another call does not end the hold")
    }

    func testTheLineShownIsThePhrasesInTurnWrappingRoundOrTheDefault() {
        XCTAssertEqual(WidgetWait.text(loading: [], step: 0), "Drawing a widget")
        XCTAssertEqual(WidgetWait.text(loading: [], step: 9), "Drawing a widget")
        XCTAssertEqual((0...6).map { WidgetWait.text(loading: ["One", "Two", "Three"], step: $0) }, ["One", "Two", "Three", "One", "Two", "Three", "One"])
        XCTAssertEqual(WidgetWait.text(loading: ["Only"], step: 12), "Only")
        XCTAssertEqual(WidgetWait.rotateMs, 2200)
        XCTAssertEqual(WidgetWait.holdMs, 10_000)
    }

    func testARowIsFoundByTheIdOfItsToolCallAndOnlyAToolRowCounts() {
        let tool = ChatItem(key: "k1", body: .tool(ToolCall(id: "b", name: "Bash", summary: "", input: .null, status: .ok, output: nil, images: [])))
        let said = ChatItem(key: "a", body: .assistant(msgID: "a", text: "hi"))
        XCTAssertTrue(WidgetWait.hasRow([said, tool], id: "b"))
        XCTAssertFalse(WidgetWait.hasRow([said, tool], id: "a"))
        XCTAssertFalse(WidgetWait.hasRow([], id: "b"))
    }

    func testTheSheenWaitsThenSweepsAcrossAndStartsAgain() {
        XCTAssertEqual(WidgetWait.sheenOffset(at: 0), -1)
        XCTAssertEqual(WidgetWait.sheenOffset(at: 0.55), -1)
        XCTAssertEqual(WidgetWait.sheenOffset(at: 2.79), 1, accuracy: 0.001)
        XCTAssertGreaterThan(WidgetWait.sheenOffset(at: 1.0), -1)
        XCTAssertEqual(WidgetWait.sheenOffset(at: 2.8 + 0.1), -1, "a new loop starts at the left edge")
        XCTAssertGreaterThan(WidgetWait.sheenOffset(at: 1.0), 0, "it moves quickly at first")
    }
}
