import XCTest
@testable import GhostShellKit

/// The cases of test/search-rules.test.mjs for Move to and Nest under.
final class FindRulesTests: XCTestCase {
    private func place(_ label: String, _ section: String) -> PlaceTarget { PlaceTarget(label: label, section: section) }
    private func row(_ id: String, title: String) -> SessionRow { SessionRow(id: id, title: title) }

    /// Home's groups after two projects' groups, as `placed()` builds them there.
    private var placed: [PlaceEntry] {
        [.place(place("Pinned", "pinned")),
         .project(name: "Website", items: [place("Checkout", "cg-checkout"), place("Release notes", "cg-release")]),
         .project(name: "Mobile app", items: [place("Store", "cg-store")]),
         .place(place("Website ideas", "cg-notes"))]
    }

    private func found(_ entries: [PlaceEntry], _ query: String) -> [FindRules.Place] { FindRules.places(entries, query) }

    func testARenamedGroupIsFoundByItsNewNameOnly() {
        let renamed: [PlaceEntry] = [.project(name: "Mobile app", items: [place("Shop front", "cg-store")])]
        XCTAssertEqual(found(renamed, "shop front").map(\.label), ["Shop front"])
        XCTAssertEqual(found(renamed, "store"), [])
    }

    func testMoveToFindsAPlaceByItsOwnNameOrItsProjectsAndAProjectsNameRanksFirst() {
        let hits = found(placed, "website")
        XCTAssertEqual(hits.map(\.label), ["Checkout", "Release notes", "Website ideas"])
        XCTAssertEqual(hits.map(\.rank), [.project, .project, .group])
        XCTAssertEqual(hits.map(\.value), ["Website", "Website", "Home"])
        XCTAssertEqual(found(placed, "store").map { [$0.label, $0.value ?? ""] }, [["Store", "Mobile app"]])
    }

    func testAProjectsNameRanksAheadOfAGroupsOwnWhicheverComesFirst() {
        let entries: [PlaceEntry] = [
            .place(place("Pinned", "pinned")),
            .project(name: "Docs", items: [place("Plans", "cg-1")]),
            .project(name: "Mobile app", items: [place("Docs sync", "cg-2"), place("Other", "cg-3")]),
            .place(place("Docs", "cg-4")),
        ]
        let hits = found(entries, "docs")
        XCTAssertEqual(hits.map(\.label), ["Plans", "Docs sync", "Docs"])
        XCTAssertEqual(hits.map(\.rank), [.project, .group, .group])
    }

    func testEachPlaceShowsItsProjectHomeOutsideProjectsAndNothingForPinnedAndRoutines() {
        let entries: [PlaceEntry] = [.place(place("Routines", "routines")), .place(place("Pinned", "pinned")),
                                     .project(name: "Website", items: [place("Checkout", "cg-1")]),
                                     .place(place("Notes", "cg-2")), .place(place("Started here", "started"))]
        let values = Dictionary(uniqueKeysWithValues: found(entries, "").map { ($0.label, $0.value) })
        XCTAssertEqual(values, ["Routines": nil, "Pinned": nil, "Checkout": "Website", "Notes": "Home", "Started here": "Home"])
    }

    func testNoPlaceHasAValueWhenNoProjectHasOne() {
        let entries: [PlaceEntry] = [.place(place("Pinned", "pinned")), .place(place("Notes", "cg-2"))]
        XCTAssertEqual(found(entries, "n").map { [$0.label, $0.value ?? "-"] }, [["Pinned", "-"], ["Notes", "-"]])
    }

    func testAPlaceIsNamedInTheNoteWithItsProject() {
        XCTAssertEqual(found(placed, "").map(\.note), ["Pinned", "Checkout in Website", "Release notes in Website", "Store in Mobile app", "Website ideas"])
    }

    func testWordsMatchAcrossAPlaceAndItsProject() {
        XCTAssertEqual(found(placed, "web check").map(\.label), ["Checkout"])
        XCTAssertEqual(found(placed, "zebra"), [])
        XCTAssertEqual(found(placed, "checkout zebra"), [])
    }

    func testTheWordHomeIsTheProjectOfThePlacesOutsideAny() {
        let entries: [PlaceEntry] = [.project(name: "Website", items: [place("Home page", "cg-1")]), .place(place("Notes", "cg-2"))]
        XCTAssertEqual(found(entries, "home").map { [$0.label, "\($0.rank)"] }, [["Notes", "project"], ["Home page", "group"]])
    }

    func testAWordInAProjectsNameMatchesOnlyAtTheStartOfAWord() {
        let entries: [PlaceEntry] = [.project(name: "Website", items: [place("Meetings", "cg-1")]), .place(place("Notes", "cg-2")), .place(place("Started here", "started"))]
        XCTAssertEqual(found(entries, "me").map { [$0.label, "\($0.rank)"] }, [["Meetings", "group"]])
        XCTAssertEqual(found(entries, "ho").map { [$0.label, "\($0.rank)"] }, [["Notes", "project"], ["Started here", "project"]])
        XCTAssertEqual(found(entries, "site").map(\.label), [])
        XCTAssertEqual(found(entries, "web").map { [$0.label, "\($0.rank)"] }, [["Meetings", "project"]])
    }

    func testAnyWordOfAProjectsNameStartsAMatchAndAPlacesOwnNameMatchesInsideAWord() {
        let entries: [PlaceEntry] = [.project(name: "Mobile app", items: [place("Store", "cg-1")]), .project(name: "Website", items: [place("Homepage", "cg-2")])]
        XCTAssertEqual(found(entries, "app").map { [$0.label, "\($0.rank)"] }, [["Store", "project"]])
        XCTAssertEqual(found(entries, "mobile app").map { [$0.label, "\($0.rank)"] }, [["Store", "project"]])
        XCTAssertEqual(found(entries, "bile").map(\.label), [])
        XCTAssertEqual(found(entries, "epage").map { [$0.label, "\($0.rank)"] }, [["Homepage", "group"]])
        XCTAssertEqual(found(entries, "web epage").map { [$0.label, "\($0.rank)"] }, [["Homepage", "group"]])
    }

    func testResultsKeepTheMenusOrderWithinARank() {
        let entries: [PlaceEntry] = [.project(name: "Website", items: [place("B", "cg-b"), place("A", "cg-a")]), .project(name: "Web", items: [place("C", "cg-c")])]
        XCTAssertEqual(found(entries, "web").map(\.section), ["cg-b", "cg-a", "cg-c"])
        XCTAssertEqual(found(entries, "web").map(\.rank), [.project, .project, .project])
    }

    func testNestUnderFindsSessionsByTitleInTheMenusOrderAndAnUntitledOneByTheWordUntitled() {
        let rows = [row("a", title: "Fix the login"), row("b", title: "Docs"), row("c", title: "Login page"), row("d", title: "")]
        XCTAssertEqual(FindRules.sessions(rows, "LOGIN").map(\.id), ["a", "c"])
        XCTAssertEqual(FindRules.sessions(rows, "fix login").map(\.id), ["a"])
        XCTAssertEqual(FindRules.sessions(rows, "untitled").map(\.id), ["d"])
        XCTAssertEqual(FindRules.sessions(rows, "zebra"), [])
    }

    func testNestUnderMatchesTheTitleOnly() {
        var shop = row("a", title: "Docs")
        shop.cwd = "/Users/me/shop"
        shop.branch = "login"
        XCTAssertEqual(FindRules.sessions([shop], "shop"), [])
        XCTAssertEqual(FindRules.sessions([shop], "login"), [])
    }

    func testWithNothingTypedAProjectsGroupsSitUnderItsNameAndTheRestUnderHome() {
        let blocks = FindRules.blocks(placed)
        XCTAssertEqual(blocks.map { $0.heading ?? "-" }, ["-", "Website", "Mobile app", "Home"])
        XCTAssertEqual(blocks.map { $0.items.map(\.label) }, [["Pinned"], ["Checkout", "Release notes"], ["Store"], ["Website ideas"]])
        let flat = FindRules.blocks([.place(place("Pinned", "pinned")), .place(place("Notes", "cg-2"))])
        XCTAssertEqual(flat.map { $0.heading ?? "-" }, ["-"], "with no project the places take no heading")
    }

    func testTheArrowsLightTheNextResultAndHoldAtTheEnds() {
        XCTAssertEqual(FindRules.step(3, from: nil, .down), 0)
        XCTAssertEqual(FindRules.step(3, from: nil, .up), 2)
        XCTAssertEqual(FindRules.step(3, from: 2, .down), 2)
        XCTAssertEqual(FindRules.step(3, from: 0, .up), 0)
        XCTAssertEqual(FindRules.step(3, from: 1, .first), 0)
        XCTAssertEqual(FindRules.step(3, from: 1, .last), 2)
        XCTAssertNil(FindRules.step(0, from: nil, .down))
    }
}
