import Foundation

/// The drawn mark of a link badge, one for each state, as the page draws them.
public enum LinkMark: String, Hashable, Sendable { case pull, draft, merge, closed, issue, done, skip }

/// The word, tone and mark of a link's badge.
public struct LinkBadgeFace: Hashable, Sendable {
    public var word: String
    public var tone: GroupTone
    public var mark: LinkMark
}

/// What the card of a link shows.
public struct LinkCardFace: Equatable, Sendable {
    public var label: String
    public var title: String
    public var repo: String
    public var state: LinkBadgeFace
    public var facts: [(name: String, word: String)]
    public var next: (text: String, tone: GroupTone)?

    public static func == (a: Self, b: Self) -> Bool {
        a.label == b.label && a.title == b.title && a.repo == b.repo && a.state == b.state
            && a.facts.map { [$0.name, $0.word] } == b.facts.map { [$0.name, $0.word] } && a.next?.text == b.next?.text && a.next?.tone == b.next?.tone
    }
}

/// What the server last said of one link, with when it said it.
public struct LinkKept: Hashable, Sendable {
    public var at: Date
    public var link: PullStatus?
    public var settling: Bool
}

/// The badge after a pull request or issue link in a reply, what its card shows, and when the app asks the server about a link. A link is the shape lib/pulls.mjs answers api/links with.
public enum LinkRules {
    /// The most links the server answers in one ask.
    public static let most = 40
    /// A reply that is still being written holds still this long before its links are asked about.
    public static let hold: TimeInterval = 0.4
    public static let settle: TimeInterval = 4
    public static let open: TimeInterval = 0.7
    public static let close: TimeInterval = 0.3

    private static let owner = "[A-Za-z0-9][A-Za-z0-9-]{0,38}"
    private static let repo = "(?!\\.{1,2}/)[A-Za-z0-9._-]{1,100}"
    private static let issueURL = "^https://github\\.com/\(owner)/\(repo)/issues/[1-9][0-9]{0,8}$"

    public static func isIssueURL(_ text: String) -> Bool { text.range(of: issueURL, options: .regularExpression) != nil }
    public static func isLinkURL(_ text: String) -> Bool { GroupRules.isPullURL(text) || isIssueURL(text) }

    private static let pullBadges: [String: LinkBadgeFace] = [
        "open": .init(word: "Open", tone: .working, mark: .pull), "draft": .init(word: "Draft", tone: .quiet, mark: .draft),
        "merged": .init(word: "Merged", tone: .ready, mark: .merge), "closed": .init(word: "Closed", tone: .error, mark: .closed),
    ]
    private static let issueBadges: [String: LinkBadgeFace] = [
        "open": .init(word: "Open", tone: .working, mark: .issue), "completed": .init(word: "Closed", tone: .ready, mark: .done),
        "not_planned": .init(word: "Not planned", tone: .quiet, mark: .skip), "duplicate": .init(word: "Duplicate", tone: .quiet, mark: .skip),
    ]
    private static let reviews = ["approved": "Approved", "changes": "Changes requested", "required": "Review required", "none": "No review yet"]
    private static let checks = ["passing": "Passing", "failing": "Failing", "running": "Running", "none": "No checks"]

    /// The answer for an address when it is a link of the kind the address names, and one the badge can say something of, else nil.
    public static func usable(_ url: String, _ link: PullStatus?) -> PullStatus? {
        guard let link, link.url.lowercased() == url.lowercased(), link.kind == (GroupRules.isPullURL(url) ? "pull" : "issue"), badge(link) != nil else { return nil }
        return link
    }

    /// The badge for a link, or nil when its state is not one the app knows.
    public static func badge(_ link: PullStatus) -> LinkBadgeFace? {
        switch link.kind {
        case "pull": pullBadges[link.state]
        case "issue": issueBadges[link.state == "open" ? "open" : link.state == "closed" ? link.reason ?? "" : ""]
        default: nil
        }
    }

    public static func card(_ link: PullStatus) -> LinkCardFace? {
        guard let state = badge(link) else { return nil }
        let pull = link.kind == "pull"
        let facts = pull ? [("Review", reviews[link.review]), ("Checks", checks[link.checks])].compactMap { name, word in word.map { (name: name, word: $0) } } : []
        let next = pull ? GroupRules.pullLine(link, nil) : nil
        return LinkCardFace(label: "\(pull ? "Pull request" : "Issue") \(link.repo) #\(link.number)", title: link.title.isEmpty ? "Untitled" : link.title,
                            repo: "\(link.repo) #\(link.number)", state: state, facts: facts, next: next.map { ($0.text, $0.tone) })
    }

    /// Whether the answer kept for a link is missing, was unfinished, or is old.
    public static func wants(_ kept: LinkKept?, now: Date = Date()) -> Bool {
        guard let kept else { return true }
        return kept.settling || now.timeIntervalSince(kept.at) > GroupRules.pullFresh
    }
}

/// What the app has been told of each link, in the order it was stored.
public struct LinkBook: Sendable {
    public private(set) var kept = Kept<LinkKept>()

    public init() {}

    public func link(_ url: String) -> PullStatus? { LinkRules.usable(url, kept[url]?.link) }

    /// Records the reply for each address of `batch`. A link the reply cannot say anything of keeps what was known, so a failed ask changes nothing visible.
    public mutating func keep(_ batch: [String], reply: LinkAnswer?, now: Date = Date()) {
        for url in batch {
            let prior = kept[url]
            kept.set(url, LinkKept(at: now, link: LinkRules.usable(url, reply?.links[url]) ?? prior?.link, settling: reply?.settling == true))
        }
        kept.trim(keeping: Set(batch))
    }

    /// The addresses in `urls` to ask about, each once, in batches the server will answer.
    public func toAsk(_ urls: [String], now: Date = Date()) -> [[String]] {
        var seen = Set<String>()
        let wanted = urls.filter { LinkRules.isLinkURL($0) && LinkRules.wants(kept[$0], now: now) && seen.insert($0).inserted }
        return GroupRules.batches(wanted, size: LinkRules.most)
    }
}

/// When a link's card opens, pins and closes, as public/ui/links.js decides it. A caller cancels its running timer on every event, then starts the one the
/// event answers with.
public struct LinkCardRule: Equatable, Sendable {
    public enum How: Equatable, Sendable { case hover, click }
    public enum Wait: Equatable, Sendable { case open, close }

    /// How the card was opened, or nil while it is shut.
    public private(set) var how: How?
    public var isOpen: Bool { how != nil }
    private var dismissedHow: How?
    private var dismissedAt: Date?

    /// A press outside the card is taken by the popover before the badge's click arrives, so a click this soon after one is the same press.
    private static let sameClick: TimeInterval = 0.5

    public init() {}

    /// The pointer reached the badge. A shut card opens on a hover after `LinkRules.open`.
    public func entered() -> Wait? { isOpen ? nil : .open }

    /// The pointer left the badge. Only a card a hover opened closes, after `LinkRules.close`.
    public func left() -> Wait? { how == .hover ? .close : nil }

    /// The pointer reached the card, which keeps it from closing, and left it, which is a leave of the badge.
    public func reachedCard() -> Wait? { nil }
    public func leftCard() -> Wait? { left() }

    /// A click or tap opens a shut card and keeps it, keeps a card a hover opened, and closes a card a click kept.
    public mutating func clicked(at now: Date) -> Wait? {
        if let was = dismissedHow, let at = dismissedAt, !isOpen, now.timeIntervalSince(at) < Self.sameClick {
            dismissedHow = nil
            how = was == .hover ? .click : nil
            return nil
        }
        how = how == .click ? nil : .click
        return nil
    }

    public mutating func opened() -> Wait? {
        if how == nil { how = .hover }
        return nil
    }

    public mutating func closed() -> Wait? {
        how = nil
        return nil
    }

    /// The popover went away by itself: a press outside, Escape.
    public mutating func dismissedBySystem(at now: Date) -> Wait? {
        dismissedHow = how
        dismissedAt = how == nil ? nil : now
        how = nil
        return nil
    }
}
