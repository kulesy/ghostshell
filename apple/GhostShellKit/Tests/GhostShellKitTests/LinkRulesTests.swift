import XCTest
@testable import GhostShellKit

final class LinkRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func pr(_ n: Int) -> String { "https://github.com/example-org/example-repo/pull/\(n)" }
    private func issue(_ n: Int) -> String { "https://github.com/example-org/example-repo/issues/\(n)" }
    private func pull(_ url: String? = nil, state: String = "open", title: String = "Fix the thing", review: String = "none", checks: String = "none", clean: Bool = false) -> PullStatus {
        PullStatus(url: url ?? pr(12), state: state, number: 12, title: title, repo: "example-org/example-repo", mine: true, review: review, checks: checks, clean: clean)
    }
    private func bug(state: String = "open", reason: String? = nil, url: String? = nil) -> PullStatus {
        PullStatus(url: url ?? issue(3), state: state, number: 3, title: "Crash on start", repo: "example-org/example-repo", kind: "issue", reason: reason)
    }

    func testAPullRequestBadgeSaysOpenDraftMergedOrClosed() {
        let said = { (state: String) in LinkRules.badge(self.pull(state: state)) }
        XCTAssertEqual(said("open"), LinkBadgeFace(word: "Open", tone: .working, mark: .pull))
        XCTAssertEqual(said("draft"), LinkBadgeFace(word: "Draft", tone: .quiet, mark: .draft))
        XCTAssertEqual(said("merged"), LinkBadgeFace(word: "Merged", tone: .ready, mark: .merge))
        XCTAssertEqual(said("closed"), LinkBadgeFace(word: "Closed", tone: .error, mark: .closed))
        XCTAssertNil(said("something new"))
    }

    func testAnIssueBadgeFollowsTheReasonItClosed() {
        XCTAssertEqual(LinkRules.badge(bug()), LinkBadgeFace(word: "Open", tone: .working, mark: .issue))
        XCTAssertEqual(LinkRules.badge(bug(state: "closed", reason: "completed")), LinkBadgeFace(word: "Closed", tone: .ready, mark: .done))
        XCTAssertEqual(LinkRules.badge(bug(state: "closed", reason: "not_planned")), LinkBadgeFace(word: "Not planned", tone: .quiet, mark: .skip))
        XCTAssertEqual(LinkRules.badge(bug(state: "closed", reason: "duplicate")), LinkBadgeFace(word: "Duplicate", tone: .quiet, mark: .skip))
        XCTAssertNil(LinkRules.badge(bug(state: "closed", reason: "unheard of")))
        XCTAssertNil(LinkRules.badge(bug(state: "closed")))
        XCTAssertNil(LinkRules.badge(bug(state: "draft", reason: "completed")))
    }

    func testAnAnswerIsUsedOnlyForTheAddressItNamesAndOfTheKindTheAddressIs() {
        XCTAssertEqual(LinkRules.usable(pr(12), pull()), pull())
        XCTAssertEqual(LinkRules.usable(issue(3), bug()), bug())
        XCTAssertNotNil(LinkRules.usable(pr(12).replacingOccurrences(of: "example-org", with: "Example-Org"), pull()))
        XCTAssertNil(LinkRules.usable(pr(13), pull()))
        XCTAssertNil(LinkRules.usable(pr(12), bug(url: pr(12))))
        XCTAssertNil(LinkRules.usable(issue(3), pull(issue(3))))
        XCTAssertNil(LinkRules.usable(pr(12), pull(state: "weird")))
        XCTAssertNil(LinkRules.usable(pr(12), nil))
    }

    func testTheCardOfAPullRequestHasItsFactsAndTheNextStep() throws {
        let link = pull(review: "approved", checks: "passing", clean: true)
        let card = try XCTUnwrap(LinkRules.card(link))
        XCTAssertEqual(card.label, "Pull request example-org/example-repo #12")
        XCTAssertEqual(card.title, "Fix the thing")
        XCTAssertEqual(card.repo, "example-org/example-repo #12")
        XCTAssertEqual(card.facts.map { [$0.name, $0.word] }, [["Review", "Approved"], ["Checks", "Passing"]])
        XCTAssertEqual(card.next?.text, "Merge the pull request")
        XCTAssertEqual(card.next?.tone, .needs)
        XCTAssertEqual(card.next?.text, GroupRules.pullLine(link, nil).text)
    }

    func testTheCardWordsEachReviewAndChecksResult() throws {
        func facts(_ review: String, _ checks: String) throws -> [[String]] { try XCTUnwrap(LinkRules.card(pull(review: review, checks: checks))).facts.map { [$0.name, $0.word] } }
        XCTAssertEqual(try facts("changes", "failing"), [["Review", "Changes requested"], ["Checks", "Failing"]])
        XCTAssertEqual(try facts("required", "running"), [["Review", "Review required"], ["Checks", "Running"]])
        XCTAssertEqual(try facts("none", "none"), [["Review", "No review yet"], ["Checks", "No checks"]])
        XCTAssertEqual(try facts("", "odd"), [])
        XCTAssertEqual(LinkRules.card(pull(state: "merged"))?.next?.text, "Merged, nothing to do")
        XCTAssertEqual(LinkRules.card(pull(state: "closed"))?.next?.tone, .quiet)
    }

    func testTheCardOfAnIssueHasNoFactsOrNextStepAndAnEmptyTitleIsUntitled() throws {
        let card = try XCTUnwrap(LinkRules.card(bug(state: "closed", reason: "not_planned")))
        XCTAssertEqual(card.label, "Issue example-org/example-repo #3")
        XCTAssertEqual(card.state, LinkBadgeFace(word: "Not planned", tone: .quiet, mark: .skip))
        XCTAssertTrue(card.facts.isEmpty)
        XCTAssertNil(card.next)
        XCTAssertEqual(LinkRules.card(pull(title: ""))?.title, "Untitled")
        XCTAssertNil(LinkRules.card(pull(state: "odd")))
    }

    func testOnlyThePlainAddressOfAPullRequestOrIssueIsALink() {
        XCTAssertTrue(LinkRules.isLinkURL(pr(1)))
        XCTAssertTrue(LinkRules.isLinkURL(issue(1)))
        for url in [pr(1) + "/files", issue(1) + "#issuecomment-1", "https://github.com/o/r", "https://example.com/o/r/pull/1", ""] { XCTAssertFalse(LinkRules.isLinkURL(url), url) }
    }

    func testAnAnswerIsWantedWhenMissingUnfinishedOrOlderThanAMinute() {
        XCTAssertTrue(LinkRules.wants(nil, now: now))
        XCTAssertFalse(LinkRules.wants(LinkKept(at: now, link: pull(), settling: false), now: now))
        XCTAssertFalse(LinkRules.wants(LinkKept(at: now.addingTimeInterval(-60), link: pull(), settling: false), now: now))
        XCTAssertTrue(LinkRules.wants(LinkKept(at: now.addingTimeInterval(-61), link: pull(), settling: false), now: now))
        XCTAssertTrue(LinkRules.wants(LinkKept(at: now, link: pull(), settling: true), now: now))
        XCTAssertFalse(LinkRules.wants(LinkKept(at: now, link: nil, settling: false), now: now))
    }

    func testTheLinksToAskAboutAreTheMissingOrStaleOnesEachOnceInBatches() {
        var book = LinkBook()
        book.keep([pr(1)], reply: LinkAnswer(links: [pr(1): pull(pr(1))]), now: now)
        book.keep([pr(2)], reply: LinkAnswer(links: [pr(2): pull(pr(2))]), now: now.addingTimeInterval(-120))
        book.keep([issue(4)], reply: nil, now: now)
        let asked = book.toAsk([pr(1), pr(2), pr(3), pr(3), issue(4), issue(5), "https://example.com/x", pr(1) + "/files"], now: now)
        XCTAssertEqual(asked, [[pr(2), pr(3), issue(5)]])
        XCTAssertEqual(book.toAsk([pr(1)], now: now), [])
        let many = (1...(LinkRules.most * 2 + 5)).map { issue($0) }
        XCTAssertEqual(LinkBook().toAsk(many, now: now).map(\.count), [40, 40, 5])
    }

    func testAFailedAskKeepsWhatWasKnown() {
        var book = LinkBook()
        book.keep([pr(1)], reply: LinkAnswer(links: [pr(1): pull(pr(1), state: "merged")]), now: now)
        book.keep([pr(1)], reply: nil, now: now.addingTimeInterval(90))
        XCTAssertEqual(book.link(pr(1))?.state, "merged")
        XCTAssertEqual(book.kept[pr(1)]?.settling, false)
    }

    func testTheReplyDecodesIssuesAndDropsWhatItCannotRead() throws {
        let json = #"{"links":{"a":{"kind":"issue","url":"a","title":"T","repo":"o/r","number":3,"state":"closed","reason":"duplicate"},"b":5},"settling":true}"#
        let answer = try JSONDecoder().decode(LinkAnswer.self, from: Data(json.utf8))
        XCTAssertEqual(answer.links["a"]?.reason, "duplicate")
        XCTAssertNil(answer.links["b"])
        XCTAssertTrue(answer.settling)
    }
}
