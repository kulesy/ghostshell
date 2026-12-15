import Foundation

// These rules follow the page (public/ui/pick.js, tree.js, shortcuts.js and walk-focus.js), so a key does the same in both apps.

/// What is picked in the list: `ids`, the row a Shift range runs from (`anchor`), and what was picked before that anchor was set (`base`), which every range is added to.
public struct PickState: Equatable, Sendable {
    public var ids: [String]
    public var base: [String]
    public var anchor: String?
    public init(ids: [String] = [], base: [String] = [], anchor: String? = nil) { (self.ids, self.base, self.anchor) = (ids, base, anchor) }
    public static let none = PickState()
}

public enum PickRules {
    /// A row picked on its own, as the row menu's Select does.
    public static func only(_ id: String) -> PickState { PickState(ids: [id], base: [id], anchor: id) }

    /// Cmd-click: the row is picked or let go, and becomes the anchor.
    public static func toggle(_ state: PickState, _ id: String) -> PickState {
        let ids = state.ids.contains(id) ? state.ids.filter { $0 != id } : state.ids + [id]
        return PickState(ids: ids, base: ids, anchor: id)
    }

    /// Shift-click: everything from the anchor to `id` is picked, on top of `base`. With no anchor on screen it picks just `id`.
    public static func extend(_ state: PickState, _ order: [String], _ id: String) -> PickState {
        guard let to = order.firstIndex(of: id) else { return state }
        guard let anchor = state.anchor, let from = order.firstIndex(of: anchor) else { return only(id) }
        let range = order[min(from, to)...max(from, to)]
        var next = state
        next.ids = state.base + range.filter { !state.base.contains($0) }
        return next
    }

    /// Shift+Arrow from the focused row `from`: the row it moves to and the selection grown to it, or nil at the end of the list.
    /// A row that plain arrows moved off the range, or an anchor no longer drawn, makes `from` the anchor over what is picked.
    public static func step(_ state: PickState, _ order: [String], from: String, down: Bool) -> (to: String, state: PickState)? {
        guard let at = order.firstIndex(of: from) else { return nil }
        let to = at + (down ? 1 : -1)
        guard to >= 0, to < order.count else { return nil }
        let chained = state.anchor.map { order.contains($0) } == true && (from == state.anchor || state.ids.contains(from))
        let start = chained ? state : PickState(ids: state.ids, base: state.ids, anchor: from)
        return (order[to], extend(start, order, order[to]))
    }

    /// The selection with only the rows that are drawn.
    public static func prune(_ state: PickState, _ order: [String]) -> PickState {
        let drawn = Set(order)
        return PickState(ids: state.ids.filter(drawn.contains), base: state.base.filter(drawn.contains), anchor: state.anchor.flatMap { drawn.contains($0) ? $0 : nil })
    }

    /// The picked rows in screen order.
    public static func inOrder(_ state: PickState, _ order: [String]) -> [String] { order.filter { state.ids.contains($0) } }
}

/// What Cmd+A is asked to do, and where the arrows go.
public enum WalkRules {
    /// The index Alt+Down or Alt+Up lands on: the row after or before `at`, the first row when none is open, and none off either end.
    public static func nextStop(count: Int, at: Int?, down: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let at else { return 0 }
        let to = at + (down ? 1 : -1)
        return to >= 0 && to < count ? to : nil
    }

    /// The session Alt+Down or Alt+Up opens, from the drawn rows in order and the session open now.
    public static func flip(_ order: [String], from open: String?, down: Bool) -> String? {
        nextStop(count: order.count, at: open.flatMap(order.firstIndex(of:)), down: down).map { order[$0] }
    }

    public enum Key: Equatable, Sendable { case up, down, left, right, home, end, enter, a, other }

    /// The modifiers that count for a walk key. A key that carries the arrow's own flags is passed with those left out.
    public struct Mods: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Mods(rawValue: 1), option = Mods(rawValue: 2), control = Mods(rawValue: 4), shift = Mods(rawValue: 8)
    }

    /// Whether the list keeps `key` while the prompt box holds the focus for a walk. Plain Enter is one, and never sends.
    public static func isWalkKey(_ key: Key, _ mods: Mods, composing: Bool) -> Bool {
        if composing || mods.contains(.option) || mods.contains(.control) { return false }
        if mods.contains(.command) { return mods == .command && key == .a }
        if mods.contains(.shift) { return key == .up || key == .down }
        return [.up, .down, .left, .right, .home, .end, .enter].contains(key)
    }

    public enum FoldMove: Equatable, Sendable { case fold, unfold, goTo(String) }

    /// Left and Right on a row: the fold toggles, a nested row goes left to the row it is nested under, and a row with its fold open goes right to its first nested row.
    public static func foldMove(opening: Bool, hasKids: Bool, unfolded: Bool, owner: String?, firstChild: String?) -> FoldMove? {
        if hasKids && unfolded != opening { return unfolded ? .fold : .unfold }
        if !opening { return owner.map(FoldMove.goTo) }
        return firstChild.map(FoldMove.goTo)
    }

    /// Where the focus is when a key comes: in the list, in a text field, or somewhere that cannot be told.
    public enum Focus: Equatable, Sendable { case list, field, other }

    /// Cmd+A archives only with the focus in the list, or in a text field right after a walk. Any other focus keeps Select All.
    public static func archivesOnCmdA(_ focus: Focus, walking: Bool) -> Bool {
        switch focus {
        case .list: true
        case .field: walking
        case .other: false
        }
    }

    public struct Facts {
        public var modal = false
        /// An open menu: its row, or nil for a menu that has none.
        public var menu: Menu?
        public var form = false
        public var ringed: String?
        public var ringedOther = false
        public var current: String?
        public var listed: (String) -> Bool
        public var picked: [String] = []
        public struct Menu { public var session: String?; public init(session: String?) { self.session = session } }
        public init(modal: Bool = false, menu: Menu? = nil, form: Bool = false, ringed: String? = nil, ringedOther: Bool = false, current: String? = nil, picked: [String] = [], listed: @escaping (String) -> Bool) {
            (self.modal, self.menu, self.form, self.ringed, self.ringedOther, self.current, self.picked, self.listed) = (modal, menu, form, ringed, ringedOther, current, picked, listed)
        }
    }

    public enum Archive: Equatable, Sendable {
        /// The key stays with the text.
        case leave
        /// The key is taken and nothing is archived.
        case take
        case one(String)
        case many([String])
    }

    /// The session Cmd+A archives. A dialog or a name form keeps the key, an open menu names its own row (or the selection when its row is in it), and then the picked
    /// rows count ahead of a ring on a row, and only then the open session.
    public static func archiveTarget(_ f: Facts) -> Archive {
        let known: (String?) -> Bool = { $0.map(f.listed) == true }
        let chosen = f.picked.filter { f.listed($0) }
        let selection: Archive = chosen.count == 1 ? .one(chosen[0]) : .many(chosen)
        if f.modal { return .leave }
        if let menu = f.menu {
            if let id = menu.session, chosen.contains(id) { return selection }
            if let id = menu.session, f.listed(id) { return .one(id) }
            return .take
        }
        if f.form { return .leave }
        if f.ringedOther { return .take }
        if !chosen.isEmpty { return selection }
        if let id = f.ringed ?? f.current, known(id) { return .one(id) }
        return .leave
    }
}

/// How the Mac's list selection becomes the page's pick. The list holds one selection, so the open chat sits in it until a Cmd or Shift click starts a pick,
/// and then the open row leaves it and is drawn as open only, as the page draws it.
public enum MacPick {
    public enum Click: Equatable, Sendable { case plain, command, shift }

    public struct Change: Equatable, Sendable {
        public var selection: Set<String>
        public var picking: Bool
        /// The session a plain click or arrow landed on, which opens.
        public var opens: String?
    }

    /// What `now` means when the list's selection went from `was` while the person held `click`, with the session open now and whether a pick is on.
    public static func reconcile(was: Set<String>, now: Set<String>, picking: Bool, open: String?, click: Click) -> Change {
        let rest = Set(open.map { [$0] } ?? [])
        if now.isEmpty {
            // Cmd-click on the open row lifts it out of the list's selection, and the page picks it.
            if click == .command, !picking, let open, was == [open] { return Change(selection: [open], picking: true, opens: nil) }
            return Change(selection: picking ? rest : [], picking: false, opens: nil)
        }
        switch click {
        case .plain:
            if now.count == 1, let id = now.first { return Change(selection: now, picking: false, opens: id == open ? nil : id) }
            return Change(selection: now, picking: true, opens: nil)
        case .command:
            let picks = !picking && was == rest && now != rest ? now.subtracting(rest) : now
            return Change(selection: picks, picking: true, opens: nil)
        case .shift:
            return Change(selection: now, picking: true, opens: nil)
        }
    }
}
