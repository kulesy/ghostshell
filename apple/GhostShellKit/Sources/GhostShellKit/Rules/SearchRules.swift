import Foundation

// NOTE: [3 Dec 2026] EK - This file ports public/ui/search-rules.js, pull-url.js and the view rules of scopes.js, which the page's search dialog
// (public/ui/spotlight.js) reads. A change to a rule or a sentence in one needs the same change in the other.

/// What the search dialog looks through. `All` mixes projects, groups and sessions, and the others look through one kind.
public enum SearchChip: String, CaseIterable, Hashable, Sendable, Identifiable {
    case all, projects, groups, sessions, routines, scheduled, archived
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

/// A project comes first, then a group, then a session, then a session nested under another.
public enum SearchRank: Int, CaseIterable, Hashable, Sendable {
    case project, group, session, sub
    var title: String {
        switch self {
        case .project: "Projects"
        case .group: "Groups"
        case .session: "Sessions"
        case .sub: "Sub sessions"
        }
    }
}

/// Home (`id` nil) or a project. Home has no count, because it holds everything outside the projects.
public struct SearchView: Hashable, Sendable {
    public var id: String?
    public var name: String
    public var lamp: ViewLamp?
    public var count: Int?
    public var meta: String { [id == nil ? "Everything outside projects" : "Project", lamp.map(SearchRules.lampWords)].compactMap { $0 }.joined(separator: " · ") }
}

public struct SearchGroup: Hashable, Sendable {
    public var id: String
    public var name: String
    /// The view that holds the group: a project id, or nil for Home.
    public var view: String?
    public var lamp: ViewLamp?
    public var count: Int
    /// "Group in Home" or "Group in" and the project's name.
    public var place: String
    public var meta: String { [place, lamp.map(SearchRules.lampWords)].compactMap { $0 }.joined(separator: " · ") }
}

public struct SearchSession: Hashable, Sendable {
    public var row: SessionRow
    /// How many runs a routine has, for the Routines chip.
    public var runs: Int?
    /// The links of the session that the words naming a pull request found, as `owner/repo#7969`.
    public var pulls: [String] = []
}

public enum SearchTarget: Hashable, Sendable {
    case newSession, newSessionInHome, routines, scheduled, scheduledNew
    case scheduledForm(String)
}

public struct SearchAction: Hashable, Sendable {
    public var title: String
    /// An SF Symbol name.
    public var icon: String
    public var hint: String?
    public var target: SearchTarget
}

public struct SearchItem: Hashable, Sendable, Identifiable {
    public enum Content: Hashable, Sendable {
        case view(SearchView), group(SearchGroup), session(SearchSession), action(SearchAction)
    }
    public var id: String
    public var content: Content

    public var rank: SearchRank? {
        switch content {
        case .view: .project
        case .group: .group
        case .session(let s): s.row.parent == nil ? .session : .sub
        case .action: nil
        }
    }
}

public struct SearchSection: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var items: [SearchItem]
}

public enum SearchRules {
    public static let recent = 8
    public static let shown = 50

    public static func lampWords(_ lamp: ViewLamp) -> String { lamp == .waiting ? "needs you" : "working" }

    public static func wordsOf(_ query: String) -> [String] { query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Whether every one of the lower case words is in the text. No words match anything.
    public static func hasWords(_ text: String, _ words: [String]) -> Bool {
        let lower = text.lowercased()
        return words.allSatisfy(lower.contains)
    }

    // MARK: Pull requests

    public struct PullReference: Hashable, Sendable {
        public var number: Int
        /// `owner/repo` when the word was an address, else nil.
        public var repo: String?
    }

    private static let owner = "[A-Za-z0-9][A-Za-z0-9-]{0,38}"
    private static let repoName = "(?!\\.{1,2}/)[A-Za-z0-9._-]{1,100}"
    private static let number = "[1-9][0-9]{0,8}"
    private static let reference = try! NSRegularExpression(pattern: "^(?:#|pull/)?(\(number))$", options: .caseInsensitive)
    private static let address = try! NSRegularExpression(pattern: "^(?:https?://)?(?:www\\.)?github\\.com/(\(owner))/(\(repoName))/pull/(\(number))(?:/[^?#]*)?(?:[?#].*)?$", options: .caseInsensitive)

    /// A search word read as a pull request: 7969, #7969 and pull/7969 give a number alone, and an address in any of the forms people paste gives its
    /// repo too. Anything else is nil, and so is a number that is not the shape of one (0, 007, 12abc).
    public static func pullReference(_ word: String) -> PullReference? {
        let whole = NSRange(word.startIndex..., in: word)
        func group(_ match: NSTextCheckingResult, _ at: Int) -> String { Range(match.range(at: at), in: word).map { String(word[$0]) } ?? "" }
        if let match = reference.firstMatch(in: word, range: whole) { return Int(group(match, 1)).map { PullReference(number: $0, repo: nil) } }
        if let match = address.firstMatch(in: word, range: whole) { return Int(group(match, 3)).map { PullReference(number: $0, repo: "\(group(match, 1))/\(group(match, 2))") } }
        return nil
    }

    /// Whether a link in the form owner/repo#7969 is the pull request the reference names. The number must be the same and not a part of it, and an
    /// address also needs the same repo, without regard to case.
    public static func linkMatches(_ link: String, _ ref: PullReference) -> Bool {
        guard let at = link.lastIndex(of: "#") else { return false }
        return link[link.index(after: at)...] == String(ref.number) && (ref.repo == nil || link[..<at].lowercased() == ref.repo!.lowercased())
    }

    private static func linksFound(_ links: [String: [String]], _ row: SessionRow, _ ref: PullReference?) -> [String] {
        guard let ref else { return [] }
        return (links[row.id] ?? []).filter { linkMatches($0, ref) }
    }

    /// A session matches when each word is in its title, folder, branch or routine, or names one of the pull requests it links.
    private static func matcher(_ words: [String], _ links: [String: [String]]) -> (SessionRow) -> Bool {
        let refs = words.map(pullReference)
        return { row in
            let text = "\(row.title) \(row.cwd) \(row.branch) \(row.routine ?? "")"
            return words.enumerated().allSatisfy { i, w in hasWords(text, [w]) || !linksFound(links, row, refs[i]).isEmpty }
        }
    }

    private static func item(_ row: SessionRow, runs: Int? = nil, links: [String: [String]], words: [String]) -> SearchItem {
        let found = Set(words.flatMap { linksFound(links, row, pullReference($0)) })
        let pulls = (links[row.id] ?? []).filter(found.contains)
        return SearchItem(id: row.id, content: .session(SearchSession(row: row, runs: runs, pulls: pulls)))
    }

    // MARK: Order

    /// The items in rank order. The order within a rank is the order they came in.
    public static func ranked(_ items: [SearchItem]) -> [SearchItem] {
        items.enumerated().sorted { a, b in
            let (x, y) = (a.element.rank?.rawValue ?? 0, b.element.rank?.rawValue ?? 0)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    private static func withKids(_ rows: [SessionRow]) -> [SessionRow] { rows.flatMap { [$0] + $0.children } }

    /// Every live session once, newest activity first, as the page's newestFirst has it.
    private static func newestFirst(_ index: SessionIndex) -> [SessionRow] {
        let all = withKids(index.pinned + index.groups.flatMap(\.sessions) + index.routines.flatMap { ($0.latest.map { [$0] } ?? []) + $0.earlier } + index.started + index.ungrouped + index.other)
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted }.enumerated().sorted { a, b in
            let (x, y) = (a.element.lastActivityAt ?? .distantPast, b.element.lastActivityAt ?? .distantPast)
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Views and groups

    private static func lamp(_ states: [SessionState]) -> ViewLamp? { states.contains(.waiting) ? .waiting : states.contains(.working) ? .working : nil }

    /// Home first, then each project in the order the list gives them.
    static func views(_ index: SessionIndex, idleRoutines: [IdleRoutine]) -> [SearchView] {
        [SearchView(id: nil, name: "Home", lamp: SidebarOutline.lamp(of: nil, in: index), count: nil)]
            + index.projects.map { SearchView(id: $0.id, name: $0.name, lamp: SidebarOutline.lamp(of: $0.id, in: index), count: SidebarOutline.count(of: $0.id, in: index, idleRoutines: idleRoutines)) }
    }

    /// Home's groups first and then each project's, as the sidebar and the list show them.
    private static func orderedGroups(_ index: SessionIndex) -> [SearchGroup] {
        ([nil] + index.projects.map { Optional($0.id) }).flatMap { shown in
            index.groups.filter { SidebarOutline.view($0.project, in: index) == shown }.map { g in
                let place = shown.flatMap { id in index.projects.first { $0.id == id }?.name } ?? "Home"
                let states = (withKids(g.sessions).map(\.state)) + (g.session.map { [$0.state] } ?? [])
                return SearchGroup(id: g.id, name: g.name, view: shown, lamp: lamp(states), count: withKids(g.sessions).count, place: "Group in \(place)")
            }
        }
    }

    // MARK: Sections

    private static func section(_ rank: SearchRank, _ items: [SearchItem]) -> SearchSection {
        SearchSection(id: "\(rank)", title: rank.title, items: rank == .session || rank == .sub ? Array(items.prefix(shown)) : items)
    }

    /// One section for each rank, in order, with no more than `shown` sessions in a section.
    private static func byRank(_ hits: [SearchItem]) -> [SearchSection] { SearchRank.allCases.map { rank in section(rank, hits.filter { $0.rank == rank }) } }

    /// The sections the dialog shows for a chip and a query. `scheduled` is what `api/scheduled` listed, `links` what `api/pull-links` listed and
    /// `idleRoutines` the routines with no run, which a project's count includes. `newHint` and `newHomeHint` are the keys the two new session actions show, which only a Mac has. With words typed they follow the ranks and Archived comes last,
    /// because those sessions are out of the list. With none it is browsing: All is recents, projects and actions, and Sessions is newest first.
    public static func sections(_ chip: SearchChip, index: SessionIndex, archived: [SessionRow], query: String, scheduled: [ScheduledSummary] = [],
                                links: [String: [String]] = [:], idleRoutines: [IdleRoutine] = [], newHint: String? = nil, newHomeHint: String? = nil, now: Date = Date()) -> [SearchSection] {
        let words = wordsOf(query)
        let asked = !words.isEmpty
        let keep = asked ? matcher(words, links) : { _ in true }
        let live = newestFirst(index)
        func old(_ list: [SessionRow]) -> [SearchItem] { list.filter(keep).map { item($0, links: links, words: words) } }
        func block(_ id: String, _ title: String, _ items: [SearchItem]) -> SearchSection { SearchSection(id: id, title: title, items: items) }
        switch chip {
        case .archived:
            return [block("archived", "Archived", asked ? ranked(old(archived)) : old(archived))]
        case .routines:
            let manage = hasWords("Manage routines", words) ? [block("actions", "Actions", [action("manage-routines", "Manage routines", "calendar.badge.clock", .routines)])] : []
            let runs = index.routines.compactMap { run -> (SessionRow, Int)? in
                guard let latest = run.latest else { return nil }
                return (latest, run.earlier.count + 1)
            }.filter { keep($0.0) }.map { item($0.0, runs: $0.1, links: links, words: words) }
            return manage + [block("routines", "Routines", runs)]
        case .scheduled:
            let waiting = ordered(inSidebar(scheduled)).filter { hasWords($0.title, words) }.map { s in
                action("scheduled:\(s.id)", s.title, "calendar.badge.clock", s.isPending ? .scheduledForm(s.id) : .scheduled, hint: noteOf(s, now: now).text)
            }
            let fixed = [action("manage-scheduled", "Scheduled sessions", "calendar.badge.clock", .scheduled), action("new-scheduled", "Schedule a session", "calendar.badge.plus", .scheduledNew)]
            return [block("actions", "Actions", fixed.filter { if case .action(let a) = $0.content { hasWords(a.title, words) } else { false } }), block("scheduled", "Scheduled", waiting)]
        case .sessions:
            let plain = live.filter { $0.routine == nil }
            if !asked { return [section(.session, Array(old(plain).prefix(shown)))] }
            return byRank(ranked(old(plain))).filter { $0.id == "\(SearchRank.session)" || $0.id == "\(SearchRank.sub)" }
        default: break
        }
        let projects = views(index, idleRoutines: idleRoutines).filter { v in words.allSatisfy(v.name.lowercased().contains) }.map { SearchItem(id: "view:\($0.id ?? "home")", content: .view($0)) }
        let groups = orderedGroups(index).filter { hasWords($0.name, words) }.map { SearchItem(id: "group:\($0.id)", content: .group($0)) }
        if chip == .projects { return [section(.project, projects)] }
        if chip == .groups { return [section(.group, groups)] }
        // With no project Home is the only view, and there is nothing to choose between, so All leaves the section out.
        let shownProjects = index.projects.isEmpty ? [] : projects
        if !asked {
            return [block("recents", "Recents", live.prefix(recent).map { item($0, links: [:], words: []) })]
                + (shownProjects.isEmpty ? [] : [section(.project, shownProjects)])
                + [block("actions", "Actions", [action("new", "New session", "square.and.pencil", .newSession, hint: newHint), action("new-home", "New session in Home", "square.and.pencil", .newSessionInHome, hint: newHomeHint)])]
        }
        return byRank(ranked(shownProjects + groups + old(live))) + [block("archived", "Archived", Array(ranked(old(archived)).prefix(shown)))]
    }

    private static func action(_ id: String, _ title: String, _ icon: String, _ target: SearchTarget, hint: String? = nil) -> SearchItem {
        SearchItem(id: id, content: .action(SearchAction(title: title, icon: icon, hint: hint, target: target)))
    }

    /// What a search with no result says. The Groups chip with nothing typed is empty only when there is no group. While the pull requests are
    /// still being read, a search that names one cannot say it found nothing.
    public static func emptyText(_ chip: SearchChip, query: String, reading: Bool = false) -> String {
        if reading, wordsOf(query).contains(where: { pullReference($0) != nil }) { return "Nothing matches yet. Still reading the pull requests in your sessions." }
        return chip == .groups && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No groups yet." : "Nothing matches."
    }
}
