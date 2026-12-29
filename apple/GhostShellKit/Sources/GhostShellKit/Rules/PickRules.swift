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

    /// A plain click: the row is the anchor and nothing is picked.
    public static func anchorAt(_ state: PickState, _ id: String) -> PickState {
        state.ids.isEmpty && state.anchor == id ? state : PickState(ids: [], base: [], anchor: id)
    }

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

    /// The stop an arrow walk lands on, as the page's `nextStop`: from `at` one stop on, one back, the first or the last. With no stop focused, Up and Down land on `start`.
    public static func landing(count: Int, at: Int?, key: Key, start: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let at else { return key == .up || key == .down ? min(max(start, 0), count - 1) : nil }
        let to: Int
        switch key {
        case .down: to = at + 1
        case .up: to = at - 1
        case .home: to = 0
        case .end: to = count - 1
        default: return nil
        }
        return to >= 0 && to < count ? to : nil
    }

    /// One stop of the arrow walk: a heading, a session row, or a routine's idle row or a scheduled one. The page's `STOPS` in drawn order.
    public struct WalkStop: Equatable, Sendable {
        public enum Kind: String, Sendable { case heading, session, idle, scheduled }
        public var kind: Kind
        public var id: String
        /// Whether its fold is open, or nil when it has none.
        public var fold: Bool?
        /// A routine's latest run holds that routine's id, since its fold shows the earlier runs and not a family.
        public var earlier: String?
        /// The key of the row a nested row sits under, and of the first row nested under this one while its fold is open.
        public var owner: String?
        public var firstNested: String?
        /// The keys of the routine heading and of the section heading it is drawn under.
        public var routineHead: String?
        public var section: String?
        public var key: String { Self.key(kind, id) }
        public static func key(_ kind: Kind, _ id: String) -> String { "\(kind.rawValue):\(id)" }
        public init(kind: Kind, id: String, fold: Bool? = nil, earlier: String? = nil, owner: String? = nil, firstNested: String? = nil, routineHead: String? = nil, section: String? = nil) {
            (self.kind, self.id, self.fold, self.earlier, self.owner, self.firstNested, self.routineHead, self.section) = (kind, id, fold, earlier, owner, firstNested, routineHead, section)
        }
    }

    public enum SideMove: Equatable, Sendable { case toggle, goTo(String) }

    /// Left and Right on a stop, as the page's walk: a fold that is not as the key asks flips. Otherwise a nested row goes left to the row it is nested under
    /// and a row with its fold open goes right to the first row nested under it. A row under a routine heading goes left to that heading, and any other to the section's own.
    public static func sideMove(_ stop: WalkStop, opening: Bool) -> SideMove? {
        if let open = stop.fold, open != opening { return .toggle }
        if opening { return stop.firstNested.map(SideMove.goTo) }
        if let owner = stop.owner { return .goTo(owner) }
        return [stop.routineHead, stop.section].compactMap { $0 }.first { $0 != stop.key }.map(SideMove.goTo)
    }

    /// Where the focus is when a key comes: the sidebar's own list, a text field or a web view, any other view of the main window, or somewhere that cannot be told
    /// (no window or responder, a window that is not the main one).
    public enum Focus: Equatable, Sendable { case list, outside, field, away }

    /// Cmd+A archives wherever the page's does, which is anywhere outside a text field: the list, and any other view of the main window. A text field keeps Select All,
    /// apart from the prompt box right after a walk. A focus that cannot be told keeps it too.
    public static func archivesOnCmdA(_ focus: Focus, walking: Bool) -> Bool {
        switch focus {
        case .list, .outside: true
        case .field: walking
        case .away: false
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

public typealias WalkStop = WalkRules.WalkStop
