import Foundation

/// The search in Move to and Nest under, ported from `findPlaces`, `findSessions` and `placeItems` in public/ui/search-rules.js and sessions-list.js. Change them together.
public enum FindRules {
    /// The order results come in: a project's name found, then a group's own, then sessions.
    public enum Rank: Int, Sendable { case project, group, session, sub }

    /// One place the words found. `value` is the project it is in, Home for a place outside projects when some project has places, and nil for Pinned and Routines.
    public struct Place: Hashable, Sendable, Identifiable {
        public var label: String
        public var section: String
        public var value: String?
        /// What the move's note calls it, such as "Checkout in Website".
        public var note: String
        public var rank: Rank
        public var id: String { section }
    }

    /// The Move to list with nothing typed: a project's groups under its name, and the places after the last project under Home.
    public struct PlaceBlock: Hashable, Sendable, Identifiable {
        public var heading: String?
        public var items: [PlaceTarget]
        public var id: String { heading ?? "loose:\(items.first?.section ?? "")" }
    }

    private static let fixed: Set<String> = ["pinned", "routines"]

    public static func words(_ query: String) -> [String] {
        query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Whether every one of the lower case words is in the text. No words match anything.
    public static func hasWords(_ text: String, _ words: [String]) -> Bool {
        let lower = text.lowercased()
        return words.allSatisfy { lower.contains($0) }
    }

    /// Whether the lower case word starts a word in the text, so "ho" finds Home and "me" does not.
    static func startsWord(_ text: String, _ word: String) -> Bool {
        let lower = text.lowercased()
        var from = lower.startIndex
        while from < lower.endIndex, let hit = lower.range(of: word, options: .literal, range: from..<lower.endIndex) {
            if hit.lowerBound == lower.startIndex { return true }
            let before = lower[lower.index(before: hit.lowerBound)]
            if !(before.isLetter || before.isNumber) { return true }
            from = lower.index(after: hit.lowerBound)
        }
        return false
    }

    /// The items in rank order. Within a rank they keep the order they came in.
    public static func ranked<T>(_ items: [T], by rank: (T) -> Rank) -> [T] {
        items.enumerated().sorted { a, b in
            let (x, y) = (rank(a.element).rawValue, rank(b.element).rawValue)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    /// The places Move to offers that the words find, ranked. A word is found anywhere in a place's own name or at the start of a word in its project's.
    public static func places(_ entries: [PlaceEntry], _ query: String) -> [Place] {
        let words = words(query)
        let home: String? = entries.contains { if case .project = $0 { true } else { false } } ? "Home" : nil
        let all = entries.flatMap { entry -> [Place] in
            switch entry {
            case .place(let t): [Place(label: t.label, section: t.section, value: fixed.contains(t.section) ? nil : home, note: t.label, rank: .group)]
            case .project(let name, let items): items.map { Place(label: $0.label, section: $0.section, value: name, note: "\($0.label) in \(name)", rank: .group) }
            }
        }
        func inProject(_ p: Place, _ w: String) -> Bool { p.value.map { startsWord($0, w) } ?? false }
        let found = all
            .filter { p in words.allSatisfy { hasWords(p.label, [$0]) || inProject(p, $0) } }
            .map { p -> Place in
                var p = p
                p.rank = !words.isEmpty && words.allSatisfy { inProject(p, $0) } ? .project : .group
                return p
            }
        return ranked(found) { $0.rank }
    }

    /// The sessions Nest under offers that the words find in their titles, an untitled one by the word Untitled.
    public static func sessions(_ rows: [SessionRow], _ query: String) -> [SessionRow] {
        let words = words(query)
        return ranked(rows.filter { hasWords($0.title.isEmpty ? SidebarOutline.untitled : $0.title, words) }) { _ in .session }
    }

    /// The Move to list with nothing typed, as the page's `placeItems` draws it.
    public static func blocks(_ entries: [PlaceEntry]) -> [PlaceBlock] {
        let last = entries.lastIndex { if case .project = $0 { true } else { false } }
        var blocks: [PlaceBlock] = []
        var tail: [PlaceTarget] = []
        for (n, entry) in entries.enumerated() {
            switch entry {
            case .project(let name, let items): blocks.append(PlaceBlock(heading: name, items: items))
            case .place(let t) where last.map({ n > $0 }) ?? false: tail.append(t)
            case .place(let t):
                if let at = blocks.indices.last, blocks[at].heading == nil { blocks[at].items.append(t) } else { blocks.append(PlaceBlock(heading: nil, items: [t])) }
            }
        }
        if !tail.isEmpty { blocks.append(PlaceBlock(heading: "Home", items: tail)) }
        return blocks
    }

    public enum Step: Sendable { case up, down, first, last }

    /// Where an arrow, Home or End lights next in a list of `count`, from the lit one `at` (nil for none). The ends hold.
    public static func step(_ count: Int, from at: Int?, _ step: Step) -> Int? {
        guard count > 0 else { return nil }
        switch step {
        case .down: return at.map { min($0 + 1, count - 1) } ?? 0
        case .up: return at.map { max($0 - 1, 0) } ?? count - 1
        case .first: return 0
        case .last: return count - 1
        }
    }
}
