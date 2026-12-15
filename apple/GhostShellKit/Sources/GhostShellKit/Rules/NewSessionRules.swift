import Foundation

/// Where a new session starts: a group, under a parent session, or beside a session (its folder, and its group when that group is in a project). All nil is Home.
public struct NewSessionStart: Hashable, Sendable {
    public var group: String?
    public var parent: String?
    public var beside: String?
    public init(group: String? = nil, parent: String? = nil, beside: String? = nil) { (self.group, self.parent, self.beside) = (group, parent, beside) }
}

/// What the detail pane shows, as far as the New session rule cares: the page's address for a session, a group's chat or the new session page.
public enum OpenPage: Hashable, Sendable {
    case other
    case session(String)
    case group(String)
    case newSession(NewSessionStart)
}

// These rules follow the page's `besideDraft` and `newKeyRoute` (public/ui/group-rules.js).
public enum NewSessionRules {
    /// Where a session started beside this one begins: its folder, and its group when that group is in a project, so the chat lists under that project.
    public struct Beside: Hashable, Sendable {
        public var cwd: String
        public var group: String?
    }

    /// Nil while the list lacks the session or it has no folder. A pinned session, or one in a Home group, gives its folder alone.
    public static func beside(_ index: SessionIndex, _ id: String) -> Beside? {
        guard let row = OrganiseRules.find(index, id), !row.cwd.isEmpty else { return nil }
        let root = OrganiseRules.root(index, id) ?? row
        guard !root.pinned, let group = index.groups.first(where: { $0.id == root.group }), SidebarOutline.view(group.project, in: index) != nil else {
            return Beside(cwd: row.cwd, group: nil)
        }
        return Beside(cwd: row.cwd, group: group.id)
    }

    /// Where Cmd+N and the New session items go. A session in a project group starts beside it, a group's chat in a project starts in that group, and a new session page
    /// in a project or under a parent stays. Any other page starts in the first group of the project the sidebar shows. With none, a session with a folder starts beside it
    /// and the rest start in Home.
    public static func start(_ index: SessionIndex, page: OpenPage, view chosen: String?) -> NewSessionStart {
        let first = SidebarOutline.newSessionGroup(index, view: chosen).map { NewSessionStart(group: $0) }
        func inProject(_ id: String?) -> Bool {
            guard let group = index.groups.first(where: { $0.id == id }) else { return false }
            return SidebarOutline.view(group.project, in: index) != nil
        }
        switch page {
        case .newSession(let fresh):
            if fresh.parent != nil { return fresh }
            let placed = fresh.beside.map { beside(index, $0)?.group != nil } ?? inProject(fresh.group)
            return placed ? fresh : first ?? fresh
        case .session(let id):
            let near = beside(index, id)
            if near?.group != nil { return NewSessionStart(beside: id) }
            return first ?? (near == nil ? NewSessionStart() : NewSessionStart(beside: id))
        case .group(let id):
            return inProject(id) ? NewSessionStart(group: id) : first ?? NewSessionStart()
        case .other:
            return first ?? NewSessionStart()
        }
    }
}
