import Foundation

// These rules follow the page (public/ui/tree.js, many-rules.js, pick.js, close.js, group-rules.js), and the server holds the same ones for `api/layout/*`.
// Where the page's words are shown to a person they are copied exactly.

/// One place a session can be moved to. `section` is `pinned`, `routines`, a loose list (`started`, `ungrouped`, `other`) or a group's id.
public struct PlaceTarget: Hashable, Sendable, Identifiable {
    public var label: String
    public var section: String
    public var id: String { section }
    public init(label: String, section: String) { (self.label, self.section) = (label, section) }
}

public enum PlaceEntry: Hashable, Sendable, Identifiable {
    case place(PlaceTarget)
    case project(name: String, items: [PlaceTarget])
    public var id: String {
        switch self {
        case .place(let p): p.section
        case .project(let name, _): "project:\(name)"
        }
    }
}

public struct GroupMove: Hashable, Sendable, Identifiable {
    public var label: String
    /// The project to move to, or nil for Home.
    public var project: String?
    public var id: String { project ?? "home" }
}

/// One section of the list as it is drawn, with the ids of the session rows it shows in order. A collapsed section has none.
public struct OpenSection: Hashable, Sendable {
    public var id: String
    public var rows: [String]
    public init(id: String, rows: [String]) { (self.id, self.rows) = (id, rows) }
}

/// One place a new parent can go when the picked sessions sit in different places, as the page's select lists them.
public struct ParentPlaceOption: Hashable, Sendable, Identifiable {
    public var key: String
    public var label: String
    public var place: ParentPlace
    public var id: String { key }
}

public enum OrganiseRules {
    public static let titleMax = 120
    public static let nameMax = 80
    public static let nestSelf = "A session cannot nest under itself or a session nested under it."
    public static let noGroup = "No group"
    public static let stopDetail = "Archiving stops Claude's turn and denies any approval it is waiting for. Undo brings the session back, but not the turn."

    private static let looseHomes = ["capcom": "started", "desktop": "ungrouped", "cli": "other"]
    public static let looseNames = ["started": "Started here", "ungrouped": "Ungrouped", "other": "Terminal and other"]
    public static let loose = ["started", "ungrouped", "other"]

    /// The text the page sends and compares: runs of white space become one space, and the ends are trimmed.
    public static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The loose list a session goes back to, which follows the app it came from. A routine run has none.
    public static func looseHome(_ row: SessionRow) -> String? { row.routine != nil ? nil : row.source.flatMap { looseHomes[$0] } }

    // MARK: The tree

    public static func every(_ index: SessionIndex) -> [SessionRow] {
        let lists = [index.pinned] + index.groups.map(\.sessions) + index.routines.map { ($0.latest.map { [$0] } ?? []) + $0.earlier } + [index.started, index.ungrouped, index.other]
        return lists.flatMap { $0.flatMap { [$0] + $0.children } }
    }

    public static func find(_ index: SessionIndex, _ id: String?) -> SessionRow? {
        guard let id else { return nil }
        return every(index).first { $0.id == id }
    }

    public static func root(_ index: SessionIndex, _ id: String) -> SessionRow? {
        let row = find(index, id)
        return find(index, row?.parent) ?? row
    }

    public static func descendants(_ rows: [SessionRow], of id: String) -> [SessionRow] {
        var seen: Set<String> = [id]
        var found: [SessionRow] = []
        var queue = [id]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            for row in rows where row.parent == next && seen.insert(row.id).inserted {
                found.append(row)
                queue.append(row.id)
            }
        }
        return found
    }

    public static func isRunning(_ row: SessionRow) -> Bool { GroupRules.isRunning(row) }

    public static func subsRunning(_ rows: [SessionRow], _ id: String) -> Int { descendants(rows, of: id).filter(isRunning).count }

    /// The chat header button's words and tooltip, as the page's `ArchiveButton` picks them. `below` is how many sessions under the chat are running.
    public static func archiveLabel(archived: Bool, running: Bool, below: Int) -> String {
        archived ? "Unarchive" : running || below > 0 ? "Stop and archive" : "Archive"
    }

    /// Whether the open chat is archived: no when the list holds it, else what `api/archived` said, nil until that is known.
    public static func isArchived(listed: Bool, found: Bool?) -> Bool? { listed ? false : found }

    /// A session with a chat running in it or below it is asked about before archiving, since archiving stops them.
    public static func stopsFirst(_ rows: [SessionRow], _ row: SessionRow) -> Bool { isRunning(row) || subsRunning(rows, row.id) > 0 }

    private static func topLists(_ index: SessionIndex) -> [[SessionRow]] {
        [index.pinned] + index.groups.map(\.sessions) + [index.started, index.ungrouped, index.other]
    }

    // MARK: One session

    public static func sessionTargets(_ index: SessionIndex, _ row: SessionRow) -> [PlaceEntry] {
        let own = row.pinned ? nil : row.group
        let placed = row.pinned || row.group != nil
        let home = placed ? looseHome(row) : nil
        var entries: [PlaceEntry] = []
        if row.routine != nil && placed { entries.append(.place(PlaceTarget(label: "Routines", section: "routines"))) }
        if !row.pinned { entries.append(.place(PlaceTarget(label: "Pinned", section: "pinned"))) }
        entries += groupEntries(index, leaving: { $0 == own })
        if let home { entries.append(.place(PlaceTarget(label: looseNames[home] ?? home, section: home))) }
        return entries
    }

    /// The groups of each project, then the groups of Home, as the Move to menu draws them. A group for which `skip` is true is left out.
    private static func groupEntries(_ index: SessionIndex, leaving skip: (String) -> Bool) -> [PlaceEntry] {
        func groups(_ list: [SessionGroup]) -> [PlaceTarget] { list.filter { !skip($0.id) }.map { PlaceTarget(label: $0.name, section: $0.id) } }
        let projects: [PlaceEntry] = index.projects.compactMap { p in
            let items = groups(index.groups.filter { $0.project == p.id })
            return items.isEmpty ? nil : .project(name: p.name, items: items)
        }
        return projects + groups(index.groups.filter { $0.project == nil }).map { .place($0) }
    }

    /// The other top level sessions in the list a row shows in, A to Z, with no routine run and not the parent it has already.
    public static func nestTargets(_ index: SessionIndex, _ row: SessionRow) -> [SessionRow] {
        let home = row.parent ?? row.id
        let list = topLists(index).first { $0.contains { $0.id == home } } ?? []
        return SidebarOutline.titleOrder(list.filter { $0.id != row.id && $0.id != row.parent && $0.routine == nil })
    }

    public static func staysPut(_ index: SessionIndex, _ row: SessionRow, section: String) -> Bool {
        if row.parent != nil { return false }
        if section == "pinned" { return row.pinned }
        if index.groups.contains(where: { $0.id == section }) { return row.group == section && !row.pinned }
        return row.group == nil && !row.pinned
    }

    /// Whether a drop of `row` on another row nests nothing: onto itself or a session below it, or into the family it is in already.
    public static func nestsNothing(_ index: SessionIndex, _ row: SessionRow, under parent: String) -> Bool {
        guard let top = root(index, parent) else { return true }
        return top.id == row.id || row.parent == top.id
    }

    /// The session a drop on `row` nests under, or nil when the point belongs to the section around it. The middle half of a row takes the nest,
    /// except on the `lifted` rows. Anywhere else on a nested row, a carried session from the same family stays in it, as the page's family list does.
    public static func nestAt(_ index: SessionIndex, _ carrying: [String], on row: SessionRow, middle: Bool, lifted: Set<String>) -> String? {
        if middle, row.routine == nil, !lifted.contains(row.id) { return row.id }
        guard row.parent != nil, let top = root(index, row.id), top.id != row.id else { return nil }
        return carrying.contains { find(index, $0)?.parent == top.id } ? top.id : nil
    }

    // MARK: Several sessions

    /// The picked sessions that are not under another picked one, which archiving sends because it takes the sessions below along.
    public static func topmost(_ index: SessionIndex, _ ids: [String]) -> [SessionRow] {
        let all = every(index)
        let picked = ids.compactMap { find(index, $0) }
        return picked.filter { r in !picked.contains { o in o.id != r.id && descendants(all, of: o.id).contains { $0.id == r.id } } }
    }

    /// The picked sessions a move or a nest changes on their own: those whose parent is not picked. The others travel with it.
    public static func carried(_ index: SessionIndex, _ ids: [String]) -> [SessionRow] {
        let picked = Set(ids)
        return ids.compactMap { find(index, $0) }.filter { $0.parent.map(picked.contains) != true }
    }

    /// The session to open once `gone` leave the list: the row below the last of them, else the row above it, else the nearest session in the
    /// sections below, then above. A routine's latest run gives way to its next run. Nil means Home. Follows `nextOpen` in public/ui/tree.js.
    public static func nextOpen(_ index: SessionIndex, sections: [OpenSection], gone: [String]) -> String? {
        let leaving = Set(gone)
        func stays(_ id: String) -> Bool { !leaving.contains(id) }
        func nextRun(_ id: String) -> String? { index.routines.first { $0.latest?.id == id }?.earlier.first { stays($0.id) }?.id }
        let spots = Set(gone.flatMap { [$0] + [find(index, $0)?.parent].compactMap { $0 } })
        // A nested row sits in its holder's section.
        func own(_ id: String) -> String? {
            guard let holder = root(index, id) else { return nil }
            return holder.pinned ? "pinned" : holder.group ?? (holder.routine != nil ? "routines" : looseHome(holder))
        }
        let home = sections.lastIndex { $0.rows.contains(where: spots.contains) } ?? gone.map { id in sections.firstIndex { $0.id == own(id) } ?? -1 }.max() ?? -1
        let rows = sections.indices.contains(home) ? sections[home].rows : []
        let at = rows.lastIndex(where: spots.contains) ?? -1
        if at >= 0, leaving.contains(rows[at]), let run = nextRun(rows[at]) { return run }
        return rows[(at + 1)...].first(where: stays) ?? rows[..<(at + 1)].last(where: stays)
            ?? sections.dropFirst(home + 1).flatMap(\.rows).first(where: stays) ?? sections.prefix(max(home, 0)).flatMap(\.rows).last(where: stays)
    }

    public static func refuseNest(_ index: SessionIndex, _ ids: [String], under parent: String) -> String? {
        let top = root(index, parent)
        return ids.contains(parent) || (top.map { ids.contains($0.id) } ?? false) ? nestSelf : nil
    }

    private static func placeOf(_ r: SessionRow) -> String? { r.parent != nil ? nil : r.pinned ? "pinned" : r.group ?? "loose" }

    private static func looseTarget(_ rows: [SessionRow]) -> PlaceTarget {
        let homes = Set(rows.filter { $0.routine == nil }.map { looseHome($0) })
        if homes.count == 1, let only = homes.first, let name = only { return PlaceTarget(label: looseNames[name] ?? name, section: name) }
        return PlaceTarget(label: noGroup, section: "ungrouped")
    }

    public static func manyTargets(_ index: SessionIndex, _ rows: [SessionRow]) -> [PlaceEntry] {
        func all(_ place: String) -> Bool { rows.allSatisfy { placeOf($0) == place } }
        let placed = { (r: SessionRow) in r.pinned || r.group != nil || r.parent != nil }
        let loose = rows.contains { $0.routine == nil && placed($0) }
        var entries: [PlaceEntry] = []
        if !rows.isEmpty && rows.allSatisfy({ $0.routine != nil }) && rows.contains(where: placed) { entries.append(.place(PlaceTarget(label: "Routines", section: "routines"))) }
        if !all("pinned") { entries.append(.place(PlaceTarget(label: "Pinned", section: "pinned"))) }
        entries += groupEntries(index, leaving: all)
        if loose { entries.append(.place(looseTarget(rows))) }
        return entries
    }

    public static func manyNestTargets(_ index: SessionIndex, _ ids: [String]) -> [SessionRow] {
        topLists(index).flatMap { list in SidebarOutline.titleOrder(list.filter { !ids.contains($0.id) && $0.routine == nil }) }
    }

    public static func target(_ index: SessionIndex, section: String) -> ManyTarget {
        section == "pinned" ? .pinned : .group(index.groups.contains { $0.id == section } ? section : nil)
    }

    /// What the notes call the place a section stands for.
    public static func placeName(_ index: SessionIndex, _ rows: [SessionRow], section: String) -> String {
        if section == "pinned" { return "Pinned" }
        if section == "routines" { return "Routines" }
        return index.groups.first { $0.id == section }?.name ?? looseTarget(rows).label
    }

    public static func changesNothing(_ index: SessionIndex, _ ids: [String], _ to: ManyTarget) -> Bool {
        let rows = carried(index, ids)
        switch to {
        case .parent(let parent?):
            if refuseNest(index, ids, under: parent) != nil { return true }
            return rows.allSatisfy { nestsNothing(index, $0, under: parent) }
        case .parent(nil): return rows.allSatisfy { $0.parent == nil }
        case .pinned: return rows.allSatisfy { staysPut(index, $0, section: "pinned") }
        case .group(let group): return rows.allSatisfy { staysPut(index, $0, section: group ?? looseHome($0) ?? "ungrouped") }
        }
    }

    /// The nested rows a Move out takes out, and the parent when they all have one.
    public static func leavers(_ index: SessionIndex, _ rows: [SessionRow]) -> (rows: [SessionRow], parent: SessionRow?) {
        let nested = rows.filter { $0.parent != nil }
        let parents = Set(nested.compactMap(\.parent))
        return (nested, parents.count == 1 ? find(index, parents.first) : nil)
    }

    // MARK: Groups and projects

    public static func moveTargets(_ projects: [SessionProject], _ group: SessionGroup) -> [GroupMove] {
        (group.project != nil ? [GroupMove(label: "Move to Home", project: nil)] : [])
            + projects.filter { $0.id != group.project }.map { GroupMove(label: "Move to \($0.name)", project: $0.id) }
    }

    public static func groups(_ index: SessionIndex, view: String?) -> [SessionGroup] {
        let shown = SidebarOutline.view(view, in: index)
        return index.groups.filter { SidebarOutline.view($0.project, in: index) == shown }
    }

    /// The question that asks before a group is deleted: `Delete group “Release”?`.
    public static func deleteGroupQuestion(_ group: SessionGroup) -> String { "Delete group \u{201C}\(group.name)\u{201D}?" }

    /// The detail pane's page tag while a group's own screen is up.
    public static func groupPage(_ id: String) -> String { "group:\(id)" }

    /// Whether the group's screen or its chat is on show, which a delete must leave for the empty pane, as the page's does.
    public static func isOnScreen(_ group: SessionGroup, page: String?, selected: String?) -> Bool {
        page == groupPage(group.id) || (group.session.map { $0.id == selected } ?? false)
    }

    /// What the question before a group is deleted says: where its sessions go, what happens to its chat, and that nothing is deleted.
    public static func deleteDetail(_ group: SessionGroup) -> String {
        let count = group.sessions.reduce(0) { $0 + 1 + $1.children.count }
        let lit = group.session.flatMap { s -> SessionState? in s.state == .working || s.state == .waiting ? s.state : nil }
        var parts = [count == 0 ? "It has no sessions." : count == 1 ? "1 session becomes ungrouped." : "\(count) sessions become ungrouped."]
        if group.session != nil {
            parts.append(lit.map { "Its chat is \($0 == .waiting ? "waiting for you" : "working"), so it stops, and is hidden with its transcript kept." } ?? "Its chat is hidden, and its transcript is kept.")
        }
        if count > 0 || group.session != nil { parts.append("No session is deleted.") }
        return parts.joined(separator: " ")
    }

    public static func deleteDetail(_ project: SessionProject, in index: SessionIndex) -> String {
        let groups = index.groups.filter { $0.project == project.id }.count
        let routines = index.routineProjects.values.filter { $0 == project.id }.count
        let moving = [groups > 0 ? (groups == 1 ? "group" : "\(groups) groups") : nil, routines > 0 ? (routines == 1 ? "routine" : "\(routines) routines") : nil].compactMap { $0 }
        if moving.isEmpty { return "It has no groups." }
        return "Its \(moving.joined(separator: " and ")) \(groups + routines == 1 ? "moves" : "move") to Home. No group, routine or session is deleted."
    }

    // MARK: Words

    public static func sessions(_ n: Int) -> String { n == 1 ? "1 session" : "\(n) sessions" }
    public static func subSessions(_ n: Int) -> String { "\(n) sub session\(n == 1 ? "" : "s")" }
    public static func withSubs(_ n: Int) -> String { n > 0 ? " and \(subSessions(n))" : "" }

    public static func movedNote(_ n: Int, to place: String) -> String { "Moved \(sessions(n)) to \(place)." }
    public static func pinnedNote(_ n: Int) -> String { "Pinned \(sessions(n))." }
    public static func nestedNote(_ n: Int, under title: String) -> String { "Nested \(sessions(n)) under \u{201C}\(title)\u{201D}." }
    public static func unnestedNote(_ n: Int) -> String { "Moved \(sessions(n)) out of \(n == 1 ? "its parent" : "their parents")." }

    public static func movedOneNote(_ title: String, to place: String) -> String { "Moved \u{201C}\(title)\u{201D} to \(place)." }
    public static func pinnedOneNote(_ title: String) -> String { "Pinned \u{201C}\(title)\u{201D}." }
    public static func nestedOneNote(_ title: String, under parent: String) -> String { "Nested \u{201C}\(title)\u{201D} under \u{201C}\(parent)\u{201D}." }
    public static func unnestedOneNote(_ title: String, from parent: String) -> String { "Moved \u{201C}\(title)\u{201D} out of \u{201C}\(parent)\u{201D}." }
    public static func manyUndoNote(_ n: Int) -> String { "Put \(sessions(n)) back." }
    public static func orderedNote(_ name: String, up: Bool) -> String { "Moved \u{201C}\(name)\u{201D} \(up ? "up" : "down")." }
    public static func orderedBesideNote(_ name: String, beside: String, side: OrderSide) -> String { "Moved \u{201C}\(name)\u{201D} \(side == .before ? "above" : "below") \u{201C}\(beside)\u{201D}." }
    public static func movedGroupNote(_ name: String, to project: String) -> String { "Moved \u{201C}\(name)\u{201D} to \(project)." }
    public static func parentNote(_ title: String, count: Int) -> String { "Made \u{201C}\(title)\u{201D} the parent of \(sessions(count))." }

    /// What the note says once a new parent is taken back: gone when it had no messages, archived when it had, and stopped too when it was working.
    public static func parentUndoNote(_ title: String, removed: Bool, stopped: Bool) -> String {
        let name = "\u{201C}\(title)\u{201D}"
        if removed { return "Took back \(name)." }
        return stopped ? "Took back \(name), stopped it and archived it, since it was working." : "Took back \(name) and archived it, since it has messages."
    }

    public static func unarchiveNote(restored: Int, total: Int, subs: Int = 0, reason: String = "") -> String {
        if restored == total { return "Unarchived \(sessions(total))\(withSubs(subs))." }
        if restored == 0 { return "Not unarchived: \(sentence(reason))" }
        return "Unarchived \(restored) of \(sessions(total))\(withSubs(subs)). Not unarchived: \(sentence(reason))"
    }

    // MARK: New parent

    private static let trailing = try! NSRegularExpression(pattern: "[\\s\\-:\\u2010-\\u2015\\u2212]+$")

    /// Cuts a title to `room` characters at a word boundary, or in the middle of a word when its first word is longer than that.
    private static func cutAt(_ title: String, _ room: Int) -> String {
        let letters = Array(title)
        if letters.count <= room { return title }
        var kept = ""
        for word in title.split(separator: " ", omittingEmptySubsequences: false) {
            let next = kept.isEmpty ? String(word) : "\(kept) \(word)"
            if next.count > room { break }
            kept = next
        }
        return kept.isEmpty ? String(letters.prefix(room)) : kept
    }

    /// The title a new parent starts with: the words the titles begin with in common when that is two words or eight characters, else the first title and how many more there are.
    public static func parentTitle(_ titles: [String], max: Int = titleMax) -> String {
        let words = titles.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        let first = (words.first ?? []).joined(separator: " ")
        if words.count < 2 { return cutAt(first, max) }
        var lead: [String] = []
        for (at, word) in words[0].enumerated() {
            if !words.allSatisfy({ $0.indices.contains(at) && $0[at].lowercased() == word.lowercased() }) { break }
            lead.append(word)
        }
        var common = lead.joined(separator: " ")
        common = trailing.stringByReplacingMatches(in: common, range: NSRange(common.startIndex..., in: common), withTemplate: "")
        if common.split(separator: " ").count >= 2 || common.count >= 8 { return cutAt(common, max) }
        let more = " and \(words.count - 1) more"
        return "\(cutAt(first, max - more.count))\(more)"
    }

    private static func placeKey(_ r: SessionRow) -> String { r.pinned ? "pinned" : r.group ?? "loose" }

    /// The places the picked sessions are in, once each in the order given, for the choice a new parent asks for when they differ.
    public static func parentPlaces(_ index: SessionIndex, _ ids: [String]) -> [ParentPlaceOption] {
        var found: [ParentPlaceOption] = []
        for id in ids {
            guard let r = root(index, id) else { continue }
            let key = placeKey(r)
            if found.contains(where: { $0.key == key }) { continue }
            let label = r.pinned ? "Pinned" : r.group.map { g in index.groups.first { $0.id == g }?.name ?? g } ?? looseNames["started"]!
            found.append(ParentPlaceOption(key: key, label: label, place: ParentPlace(group: r.pinned ? nil : r.group, pinned: r.pinned)))
        }
        return found
    }

    /// What the question says before archiving one session whose family has sessions running or waiting on the owner. `itself` is whether the session is one of them.
    public static func familyDetail(subs: Int, itself: Bool) -> String {
        let one = subs == 1
        if itself { return "It and \(subSessions(subs)) under it are running or waiting on you. Archiving stops them and denies any approval they are waiting for. Undo brings the sessions back, but not the turns." }
        return "\(one ? "1 sub session is" : "\(subs) sub sessions are") running or waiting on you. Archiving stops \(one ? "it" : "them") and denies any approval \(one ? "it is" : "they are") waiting for. Undo brings the sessions back, but not the \(one ? "turn" : "turns")."
    }

    public static func stopQuestion(subs: Int, itself: Bool) -> String { subs > 0 ? familyDetail(subs: subs, itself: itself) : stopDetail }

    /// What the question before a batch says: how many are running, and what archiving them does. `subs` is how many sessions below them are running too.
    public static func batchStopDetail(running: Int, subs: Int = 0) -> String {
        let n = running + subs
        let one = n == 1
        if subs > 0 {
            return "\(one ? "1 session is" : "\(n) sessions are") running or waiting on you, \(running > 0 ? "\(subs) of them under a picked session" : "all under a picked session"). Archiving stops Claude's turn in \(one ? "it" : "each") and denies any approval it is waiting for. Undo brings the sessions back, but not the \(one ? "turn" : "turns")."
        }
        return "\(one ? "1 of them is running" : "\(running) of them are running"). Archiving stops Claude's turn in \(one ? "it" : "each") and denies any approval it is waiting for. Undo brings the sessions back, but not the \(one ? "turn" : "turns")."
    }

    private static func sentence(_ text: String) -> String { text.last.map { ".!?".contains($0) } == true ? text : "\(text)." }

    /// `name` words a lone archived session by its title, as the page does.
    public static func archiveNote(archived: Int, total: Int, stopped: Int = 0, subs: Int = 0, reason: String = "", name: String? = nil) -> String {
        let stops = stopped > 0 ? "\(subs > 0 ? "," : "") and stopped \(stopped)" : ""
        if archived == total { return "Archived \(total == 1 ? name.map { "\u{201C}\($0)\u{201D}" } ?? sessions(total) : sessions(total))\(withSubs(subs))\(stops)." }
        if archived == 0 { return "Not archived: \(sentence(reason))" }
        return "Archived \(archived) of \(sessions(total))\(withSubs(subs))\(stops). Not archived: \(sentence(reason))"
    }

    // MARK: Account pins

    public static let pickNote = "Takes effect at the next start. A running turn keeps its account."
    public static let chromeNote = "Chrome works only on the account its extension is signed into."

    /// One line of the Account menu. `account` is what picking it pins, nil meaning the active account. A checked line, or a disabled one, picks nothing.
    public struct AccountChoice: Hashable, Sendable, Identifiable {
        public var id: String
        public var label: String
        public var account: String?
        public var checked: Bool
        public var picks: Bool
    }

    public static func accountName(_ accounts: [Account], _ id: String?) -> String { accounts.first { $0.id == id }?.name ?? "" }

    /// The muted value on an Account menu item: the pinned account's name, "Removed" for one that is gone, and nothing when nothing is pinned.
    public static func accountValue(_ accounts: [Account], _ pin: String?) -> String? {
        pin.map { id in accountName(accounts, id).isEmpty ? "Removed" : accountName(accounts, id) }
    }

    public static func chromeOnName(_ accounts: [Account], _ a: Account) -> String { a.chromeOn.map { accountName(accounts, $0) } ?? "" }

    /// The page's pick: shown when the server pins and there is a choice to make, or something is already pinned.
    public static func offersAccountPick(_ features: SessionFeatures?, _ accounts: [Account]?, pin: String?) -> Bool {
        features?.accountPins == true && accounts != nil && (pin != nil || (accounts?.count ?? 0) > 1)
    }

    /// Whom "Active account" runs as: nobody in particular when the session holds its own pin.
    public static func accountFollows(_ accounts: [Account], _ row: SessionRow) -> String { row.accountPin != nil ? "" : accountName(accounts, row.account) }

    public static func accountChoices(_ accounts: [Account], pin: String?, follows: String) -> [AccountChoice] {
        let listed = accounts.map { a -> AccountChoice in
            let note = a.signedOut ? " (signed out)" : !chromeOnName(accounts, a).isEmpty ? " (no Chrome)" : ""
            return AccountChoice(id: a.id, label: a.name + note, account: a.id, checked: a.id == pin, picks: a.id != pin && !(a.signedOut))
        }
        let removed = pin.flatMap { id in accountName(accounts, id).isEmpty ? AccountChoice(id: id, label: "Removed account", account: id, checked: true, picks: false) : nil }
        return [AccountChoice(id: "", label: follows.isEmpty ? "Active account" : "Active account (\(follows))", account: nil, checked: pin == nil, picks: pin != nil)] + listed + (removed.map { [$0] } ?? [])
    }

    /// The choices under "If <pin> runs out": each other account, then staying on the pin. Ported from accountItems in public/ui/account-rules.js. Change them together.
    public struct AccountSpill: Hashable, Sendable {
        public var title: String
        public var choices: [AccountChoice]
    }

    /// Nil unless something is pinned to an account that is still listed and there is another account to spill to. `overflow` is the account it spills to now.
    public static func accountSpill(_ accounts: [Account], pin: String?, overflow: String?) -> AccountSpill? {
        let pinName = accountName(accounts, pin)
        guard let pin, !pinName.isEmpty, accounts.count > 1 else { return nil }
        let others = accounts.filter { $0.id != pin }.map { a -> AccountChoice in
            let note = a.signedOut ? " (signed out)" : !chromeOnName(accounts, a).isEmpty ? " (no Chrome)" : ""
            return AccountChoice(id: "overflow:\(a.id)", label: a.name + note, account: a.id, checked: a.id == overflow, picks: a.id != overflow && !a.signedOut)
        }
        let stay = AccountChoice(id: "overflow:", label: "Stay on \(pinName)", account: nil, checked: overflow == nil, picks: overflow != nil)
        return AccountSpill(title: "If \(pinName) runs out", choices: others + [stay])
    }

    /// The account a new session will run on, as `api/new` works it out: its own pick, then the pin of the group it joins, then that group's project, then the active account.
    /// A parent's own pin comes before the group's. Ported from draftAccount in public/ui/account-rules.js. Change them together.
    public static func draftAccount(_ index: SessionIndex, _ accounts: [Account]?, group: String?, parent: String? = nil, pick: String?) -> String? {
        if let pick { return pick }
        if let parent, let up = root(index, parent), let account = up.account, up.accountFrom != "active" { return account }
        let pinsGroup = GroupRules.sections.first { $0.id == group }?.pins == true
        if index.features?.accountPins == true, !pinsGroup, let held = index.groups.first(where: { $0.id == group }) {
            if let account = held.account { return account }
            if let account = index.projects.first(where: { $0.id == held.project })?.account { return account }
        }
        return accounts?.first { $0.active }?.id
    }

    /// What the composer shows for a chat: whether it offers the pick, the chat's own pin and where it spills to, the account it runs on, and whom "Active account" follows.
    public struct ChatAccount: Hashable, Sendable {
        public var offered: Bool
        public var pin: String?
        public var overflow: String?
        public var shown: String?
        public var follows: String
    }

    /// An existing chat. A group's own chat has an account to show but no pick of its own. Ported from chatAccount in public/ui/account-rules.js. Change them together.
    /// The label is the account the process runs on, which is not the row's while it finishes a turn or holds a job there. `status` is the chat's.
    public static func chatAccount(_ index: SessionIndex, _ accounts: [Account]?, id: String, status: ChatStatus? = nil) -> ChatAccount {
        let row = find(index, id)
        let pin = row?.accountPin
        let shown = row ?? index.groups.compactMap(\.session).first { $0.id == id }
        return ChatAccount(offered: row != nil && offersAccountPick(index.features, accounts, pin: pin), pin: pin, overflow: pin != nil ? row?.accountOverflow : nil,
                           shown: runningApart(shown, status) ?? shown?.account, follows: row.map { accountFollows(accounts ?? [], $0) } ?? "")
    }

    /// A session that has not started: `picked` is its own pick, `group` the group it will start in and `parent` the session it nests under.
    public static func chatAccount(_ index: SessionIndex, _ accounts: [Account]?, group: String?, parent: String? = nil, picked: String?) -> ChatAccount {
        ChatAccount(offered: offersAccountPick(index.features, accounts, pin: picked), pin: picked, overflow: nil, shown: draftAccount(index, accounts, group: group, parent: parent, pick: picked),
                    follows: accountName(accounts ?? [], draftAccount(index, accounts, group: group, parent: parent, pick: nil)))
    }

    /// The account a chat's process runs on when that is not the one its row says, or nil. A stopped chat has no process to differ. Ported from runningApart in public/ui/account-rules.js. Change them together.
    public static func runningApart(_ row: SessionRow?, _ status: ChatStatus?) -> String? {
        guard let status, status.running, let on = status.account, !on.isEmpty, let to = row?.account, !to.isEmpty, on != to else { return nil }
        return on
    }

    /// The small label before the model: the account's name, shown only when more than one is listed. Ported from accountLabel in public/ui/account-rules.js. Change them together.
    public static func accountLabel(_ accounts: [Account]?, _ id: String?) -> String { (accounts?.count ?? 0) > 1 ? accountName(accounts ?? [], id) : "" }

    /// The line under the pick: definite when the survey found Chrome on another account, else the static limit.
    public static func accountChromeNote(_ accounts: [Account]) -> String {
        let name = accounts.map { chromeOnName(accounts, $0) }.first { !$0.isEmpty }
        return name.map { "Chrome is on \($0), so work on another account can't reach it." } ?? chromeNote
    }
}
