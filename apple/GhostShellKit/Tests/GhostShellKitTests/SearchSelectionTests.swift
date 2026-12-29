import XCTest
@testable import GhostShellKit

final class SearchSelectionTests: XCTestCase {
    private let keys = ["a", "b", "c", "d"]

    func testFirstSelectsTheFirstResult() {
        XCTAssertEqual(SearchHold.first.selected(in: keys), 0)
        XCTAssertEqual(SearchHold.first.selected(in: []), 0)
    }

    func testHoldAtKeepsTheKeyAndPosition() {
        XCTAssertEqual(SearchHold.at(keys, 2), SearchHold(key: "c", at: 2))
        XCTAssertEqual(SearchHold.at(keys, 9), SearchHold(key: nil, at: 9))
    }

    func testSelectionFollowsItsKeyWhenResultsMoveAround() {
        let held = SearchHold.at(keys, 2)
        XCTAssertEqual(held.selected(in: ["x", "a", "b", "c", "d"]), 3)
        XCTAssertEqual(held.selected(in: keys), 2)
    }

    func testSelectionKeepsItsPositionWhenItsKeyIsGone() {
        let held = SearchHold.at(keys, 2)
        XCTAssertEqual(held.selected(in: ["a", "b", "d"]), 2)
        XCTAssertEqual(held.selected(in: ["a"]), 0)
        XCTAssertEqual(held.selected(in: []), 0)
    }

    func testSelectionFallsBackOnWhereItsKeyLastWas() {
        let held = SearchHold.at(keys, 2).settled(in: ["x", "a", "b", "c", "d"])
        XCTAssertEqual(held, SearchHold(key: "c", at: 3))
        XCTAssertEqual(held.selected(in: ["x", "a", "b", "d"]), 3)
        XCTAssertEqual(SearchHold.first.settled(in: keys), .first)
    }

    func testStepStopsAtEitherEnd() {
        XCTAssertEqual(SearchHold.step(keys, from: 0, by: -1), SearchHold(key: "a", at: 0))
        XCTAssertEqual(SearchHold.step(keys, from: 3, by: 1), SearchHold(key: "d", at: 3))
        XCTAssertEqual(SearchHold.step(keys, from: 1, by: 1), SearchHold(key: "c", at: 2))
        XCTAssertEqual(SearchHold.step(keys, from: 0, by: 99), SearchHold(key: "d", at: 3))
    }

    func testBesideTakesTheNextThenThePreviousThenFirst() {
        XCTAssertEqual(SearchHold.beside(keys, 1), SearchHold(key: "c", at: 1))
        XCTAssertEqual(SearchHold.beside(keys, 3), SearchHold(key: "c", at: 2))
        XCTAssertEqual(SearchHold.beside(["a"], 0), .first)
    }
}
