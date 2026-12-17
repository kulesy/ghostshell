import Foundation

/// The rules of the panel a server without `subStatus` draws above a group's chat, ported from `public/ui/group-rules.js` and `public/ui/group-status.js`.
extension GroupRules {
    /// The archived sessions drawn before Show more, since a group can hold hundreds.
    public static let archivedShown = 100

    /// The sessions of a group as the list gives them, with those nested under each. The archived ones are not in it.
    public static func members(of target: GroupTarget) -> [SessionRow] { withKids(target.sessions) }

    /// Each part's sessions, newest first, ties by id.
    public static func buckets(_ rows: [SessionRow], now: Date = Date()) -> [GroupBucket: [SessionRow]] {
        var found = Dictionary(uniqueKeysWithValues: GroupBucket.allCases.map { ($0, [SessionRow]()) })
        for row in rows { found[bucket(of: row, now: now), default: []].append(row) }
        return found.mapValues { $0.sorted(by: newestFirst) }
    }

    /// "2 need you · 3 working · 12 recent · 140 more". The more is the idle and the archived, whose count the list gives apart from its rows.
    public static func statusSummary(_ buckets: [GroupBucket: [SessionRow]], archived: Int) -> String {
        func count(_ bucket: GroupBucket) -> Int { buckets[bucket]?.count ?? 0 }
        let more = count(.idle) + archived
        let parts = [
            count(.needs) > 0 ? "\(count(.needs)) \(count(.needs) == 1 ? "needs" : "need") you" : "",
            count(.working) > 0 ? "\(count(.working)) working" : "",
            count(.recent) > 0 ? "\(count(.recent)) recent" : "",
            more > 0 ? "\(more) more" : "",
        ].filter { !$0.isEmpty }
        return parts.isEmpty ? "No sessions yet" : parts.joined(separator: " · ")
    }

    /// A fold kept per group: a group is in the set only while it is not in its usual state.
    public static func flipped(_ all: Set<String>, _ id: String) -> Set<String> {
        var next = all
        if !next.insert(id).inserted { next.remove(id) }
        return next
    }

    /// A member's second line: folder, branch and state. An archived session shows no state, which says nothing now.
    public static func memberMeta(_ row: SessionRow, home: String = NSHomeDirectory()) -> String {
        [SidebarOutline.folderName(row.cwd, home: home), row.branch, row.archived ? "" : SidebarOutline.stateWord(row)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// How many more archived sessions Show more adds: the page's next hundred, or what is left.
    public static func showMore(total: Int, limit: Int) -> Int { max(0, min(total - limit, archivedShown)) }

    /// Where the focus can go when a card is archived, nearest first: the sessions that move up into its place, then the card after it and the card before it.
    /// `drawn` is every card on show in order, and the archived card's own sub cards are not neighbours.
    public static func landing(after id: String, drawn: [SessionRow], rows: [SessionRow]) -> [String] {
        let gone = Set([id] + descendants(rows, of: id).map(\.id))
        let at = drawn.firstIndex { $0.id == id } ?? drawn.endIndex
        let after = drawn[min(at + 1, drawn.endIndex)...].first { !gone.contains($0.id) }?.id
        let before = drawn[..<at].last { !gone.contains($0.id) }?.id
        return rows.filter { $0.parent == id }.map(\.id) + [after, before].compactMap { $0 }
    }
}
