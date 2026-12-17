import SwiftUI
import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// The room a reply leaves for a link's badge, and which links are watched. The drawing itself is in the Mac shots.
final class LinkBadgeTextTests: XCTestCase {
    private let pull = "https://github.com/kulesy/ghostshell/pull/7"
    private let issue = "https://github.com/kulesy/ghostshell/issues/9"

    private func inlines(_ address: String) -> [MDInline] {
        [.text("see "), .link(text: [.text("it")], url: URL(string: address)!), .text(" now")]
    }

    func testALinkWithABadgeIsFollowedByATaggedGap() {
        let text = MarkdownText.attributed(inlines(pull), room: { _ in 80 })
        let gaps = text.runs.filter { $0[BadgeGapKey.self] != nil }
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?[BadgeGapKey.self], pull)
        XCTAssertEqual(String(text.characters), "see it\(ChatStyle.codePad) now")
    }

    func testALinkWithNoBadgeKnownLeavesNoGap() {
        let text = MarkdownText.attributed(inlines(pull), room: { _ in nil })
        XCTAssertTrue(text.runs.allSatisfy { $0[BadgeGapKey.self] == nil })
        XCTAssertEqual(String(text.characters), "see it now")
    }

    func testTheGapIsNotPartOfTheLink() {
        let text = MarkdownText.attributed(inlines(pull), room: { _ in 80 })
        let linked = text.runs.filter { $0.link != nil }
        XCTAssertEqual(linked.count, 1)
        XCTAssertEqual(String(text[linked[0].range].characters), "it")
    }

    func testWatchedLinksAreThePullAndIssueLinksOnceEachInOrder() {
        let blocks: [MDBlock] = [
            .paragraph(inlines(issue) + inlines(pull)),
            .heading(level: 2, inlines(issue)),
            .paragraph(inlines("https://example.com/pull/1")),
        ]
        XCTAssertEqual(MarkdownPieces.linkURLs(blocks), [issue, pull])
    }

    #if os(macOS)
    func testTheGapIsLeftOutOfACopy() {
        let text = MarkdownText.attributed(inlines(pull), room: { _ in 80 })
        let source = LeafSource(text)
        XCTAssertEqual(source.skips.count, 1)
        XCTAssertEqual(SelectionRules.slice(source.text, from: 0, to: source.text.count, skipping: source.skips), "see it now")
        XCTAssertEqual(source.links.first?.range, 4..<6)
    }

    func testEachBadgeKnowsTheWholeLinkItFollows() {
        let url = URL(string: pull)!
        let source = LeafSource(MarkdownText.attributed([.text("see "), .link(text: [.text("the "), .code("x")], url: url), .text(" and "), .link(text: [.text("again")], url: url)], room: { _ in 40 }))
        XCTAssertEqual(source.badged.count, 2)
        XCTAssertEqual(source.badged.first, 4..<11, "the code and its padding are part of the link")
        XCTAssertEqual(source.badged.last.map { String(Array(source.text)[$0]) }, "again")
    }

    func testAWiderBadgeWordChangesTheSourceWhileTheTextStaysTheSame() {
        let open = LeafSource(MarkdownText.attributed(inlines(pull), room: { _ in 58 }))
        let merged = LeafSource(MarkdownText.attributed(inlines(pull), room: { _ in 66 }))
        XCTAssertEqual(open.text, merged.text)
        XCTAssertEqual(open.gaps.count, 1)
        XCTAssertNotEqual(open.gaps, merged.gaps)
        XCTAssertNotEqual(open, merged)
    }
    #endif
}
