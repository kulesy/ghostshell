import Foundation

// NOTE: [7 Nov 2026] EK - These types mirror the JSON of the `api/sessions` handler in server.mjs, which names this file in turn.
// Decoding here is lenient, so a field the server renames is dropped with no error and reads as empty.

/// What a session is doing, as the server words it. A word this app does not know is kept, never an error.
public enum SessionState: Hashable, Sendable, Decodable {
    case working, waiting, active, idle
    case other(String)

    public init(from decoder: Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        self = switch word {
        case "working": .working
        case "waiting": .waiting
        case "active": .active
        case "idle": .idle
        default: .other(word)
        }
    }
}

/// The mark the server wants beside a row. Absent means none.
public enum SessionDot: Hashable, Sendable, Decodable {
    case error, awaiting, running, ready
    case other(String)

    public init(from decoder: Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        self = switch word {
        case "error": .error
        case "awaiting": .awaiting
        case "running": .running
        case "ready": .ready
        default: .other(word)
        }
    }
}

/// What stops a chat from starting, as the server words it: its pin names an account that is signed out or no longer listed.
/// Ported from `blockedBy` in lib/account-rule.mjs, which names this type in turn.
public struct SessionBlock: Hashable, Sendable, Decodable {
    /// Whoever holds the pin: a session, group, project or routine, where it is cleared or changed.
    public struct Pin: Hashable, Sendable, Decodable {
        public var kind: String
        public var id: String
        public init(kind: String, id: String) { (self.kind, self.id) = (kind, id) }
    }

    /// `removed` or `signed-out`.
    public var reason: String
    public var account: AccountRef?
    /// Where the pin sits as the chat sees it: `session`, `parent`, `routine`, `group` or `project`.
    public var from: String
    public var pin: Pin?
    public var message: String

    private enum Key: String, CodingKey { case reason, account, from, pin, message }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        reason = c.value(.reason) ?? ""
        account = c.value(.account)
        from = c.value(.from) ?? ""
        pin = c.value(.pin)
        message = c.value(.message) ?? ""
    }
    public init(reason: String, account: AccountRef? = nil, from: String = "session", pin: Pin? = nil, message: String = "") {
        (self.reason, self.account, self.from, self.pin, self.message) = (reason, account, from, pin, message)
    }
}

public struct SessionRow: Hashable, Sendable, Identifiable, Decodable {
    public var id: String
    public var title: String
    public var cwd: String
    public var branch: String
    public var state: SessionState
    public var dot: SessionDot?
    public var lastActivityAt: Date?
    public var sortAt: Date?
    /// When the session was archived, which only `api/archived` sends.
    public var archivedAt: Date?
    public var pinned: Bool
    public var archived: Bool
    public var group: String?
    public var parent: String?
    public var routine: String?
    /// The app the session came from: `capcom`, `desktop` or `cli`. It decides which loose list the session goes back to.
    public var source: String?
    /// The account the session runs on, and the account it is pinned to when it holds its own pin.
    public var account: String?
    public var accountPin: String?
    /// Where a pinned session goes when its pinned account is out of usage.
    public var accountOverflow: String?
    /// Where the account came from: `active` when nothing pins it, else `session`, `parent`, `group`, `project` or `routine`.
    public var accountFrom: String?
    /// The pinned account that is out of usage, while the session runs on its overflow instead.
    public var accountSpill: String?
    public var blocked: SessionBlock?
    /// Set for a session that runs on another computer, which has no chat on this Mac.
    public var remote: RemoteHost?
    public var children: [SessionRow]
    /// When the open turn began by this device's clock, present while a turn runs. The server sends how long it has run, so this is that long ago.
    public var turnStart: Date?

    private enum Key: String, CodingKey {
        case id, title, cwd, branch, state, dot, lastActivityAt, sortAt, archivedAt, pinned, archived, group, parent, routine, source, account, accountPin, accountOverflow, accountFrom, accountSpill, blocked, remote, children, turnMs
    }

    /// Only the id is required. Anything else the server leaves out or words differently reads as empty.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        cwd = (try? c.decode(String.self, forKey: .cwd)) ?? ""
        branch = (try? c.decode(String.self, forKey: .branch)) ?? ""
        state = (try? c.decode(SessionState.self, forKey: .state)) ?? .other("")
        dot = try? c.decode(SessionDot.self, forKey: .dot)
        lastActivityAt = c.millis(.lastActivityAt)
        sortAt = c.millis(.sortAt)
        archivedAt = c.millis(.archivedAt)
        pinned = (try? c.decode(Bool.self, forKey: .pinned)) ?? false
        archived = (try? c.decode(Bool.self, forKey: .archived)) ?? false
        group = try? c.decode(String.self, forKey: .group)
        parent = try? c.decode(String.self, forKey: .parent)
        routine = try? c.decode(String.self, forKey: .routine)
        source = try? c.decode(String.self, forKey: .source)
        account = try? c.decode(String.self, forKey: .account)
        accountPin = try? c.decode(String.self, forKey: .accountPin)
        accountOverflow = try? c.decode(String.self, forKey: .accountOverflow)
        accountFrom = try? c.decode(String.self, forKey: .accountFrom)
        accountSpill = try? c.decode(String.self, forKey: .accountSpill)
        blocked = try? c.decode(SessionBlock.self, forKey: .blocked)
        remote = c.value(.remote)
        children = lossy(c, .children)
        turnStart = (try? c.decode(Double.self, forKey: .turnMs)).map { Self.turnStart(ms: $0) }
    }

    public init(id: String, title: String = "", cwd: String = "", branch: String = "", state: SessionState = .idle, dot: SessionDot? = nil,
                lastActivityAt: Date? = nil, sortAt: Date? = nil, archivedAt: Date? = nil, pinned: Bool = false, archived: Bool = false, group: String? = nil,
                parent: String? = nil, routine: String? = nil, source: String? = nil, account: String? = nil, accountPin: String? = nil, accountOverflow: String? = nil, children: [SessionRow] = [], turnStart: Date? = nil,
                accountFrom: String? = nil, accountSpill: String? = nil, blocked: SessionBlock? = nil, remote: RemoteHost? = nil) {
        (self.id, self.title, self.cwd, self.branch, self.state, self.dot) = (id, title, cwd, branch, state, dot)
        (self.lastActivityAt, self.sortAt, self.pinned, self.archived) = (lastActivityAt, sortAt, pinned, archived)
        (self.group, self.parent, self.routine, self.source, self.children, self.turnStart) = (group, parent, routine, source, children, turnStart)
        self.archivedAt = archivedAt
        (self.account, self.accountPin, self.accountOverflow) = (account, accountPin, accountOverflow)
        (self.accountFrom, self.accountSpill, self.blocked) = (accountFrom, accountSpill, blocked)
        self.remote = remote
    }

    // The server sends how long the turn has run, so the start moves with every poll. Whole seconds keep two polls of one turn equal, and the feed skips an equal index.
    static func turnStart(ms: Double, now: Date = Date()) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 - ms / 1000).rounded())
    }
}

/// The chat of a group or of one of Home's built-in sections, as the index lists it once the chat has been booked.
public struct GroupChat: Hashable, Sendable, Decodable {
    public var id: String
    public var state: SessionState

    private enum Key: String, CodingKey { case id, state }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        state = c.value(.state) ?? .other("")
    }
    public init(id: String, state: SessionState = .idle) { (self.id, self.state) = (id, state) }
}

public struct SessionGroup: Hashable, Sendable, Identifiable, Decodable {
    public var id: String
    public var name: String
    /// The project this group belongs to, or nil for Home.
    public var project: String?
    public var sessions: [SessionRow]
    /// The group's own chat, when it has one. Deleting the group stops it if it is running.
    public var session: SessionRow?
    /// The account the group pins its sessions to, and where they go when it is out of usage.
    public var account: String?
    public var overflow: String?
    /// How many archived sessions it holds. They are not in `sessions`.
    public var archived: Int

    private enum Key: String, CodingKey { case id, name, project, sessions, session, account, overflow, archived }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        project = try? c.decode(String.self, forKey: .project)
        sessions = lossy(c, .sessions)
        session = try? c.decode(SessionRow.self, forKey: .session)
        account = try? c.decode(String.self, forKey: .account)
        overflow = try? c.decode(String.self, forKey: .overflow)
        archived = (try? c.decode(Int.self, forKey: .archived)) ?? 0
    }

    public init(id: String, name: String, project: String? = nil, sessions: [SessionRow] = [], session: SessionRow? = nil, account: String? = nil, overflow: String? = nil, archived: Int = 0) {
        (self.id, self.name, self.project, self.sessions, self.session) = (id, name, project, sessions, session)
        (self.account, self.overflow, self.archived) = (account, overflow, archived)
    }
}

/// One of Home's built-in sections (`routines`, `pinned`, `started`, `ungrouped`, `other`) and its chat.
public struct SectionEntry: Hashable, Sendable, Identifiable, Decodable {
    public var id: String
    public var session: GroupChat?
    public var archived: Int

    private enum Key: String, CodingKey { case id, session, archived }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        session = c.value(.session)
        archived = (try? c.decode(Int.self, forKey: .archived)) ?? 0
    }
}

public struct SessionProject: Hashable, Sendable, Identifiable, Decodable {
    public var id: String
    public var name: String
    public var account: String?
    public var overflow: String?
    /// The computer this project's new sessions run on, or nil for this Mac.
    public var runsOn: LinkedComputer?

    private enum Key: String, CodingKey { case id, name, account, overflow, runsOn }
    // A `runsOn` the app cannot read leaves the project in the list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        account = c.value(.account)
        overflow = c.value(.overflow)
        runsOn = c.value(.runsOn)
    }
    public init(id: String, name: String, account: String? = nil, overflow: String? = nil, runsOn: LinkedComputer? = nil) {
        (self.id, self.name, self.account, self.overflow, self.runsOn) = (id, name, account, overflow, runsOn)
    }
}

/// Which edits and reads the server takes, so the app offers only those, as the page does. A flag the server does not send reads as false.
public struct SessionFeatures: Hashable, Sendable, Decodable {
    public var many: Bool
    public var groupEdits: Bool
    public var groupRename: Bool
    public var accountPins: Bool
    public var groupSessions: Bool
    public var sectionSessions: Bool
    public var subStatus: Bool
    public var pullStatus: Bool
    public var routineProjects: Bool
    public var sendReach: Bool
    public var projectOrder: Bool
    public var newParent: Bool
    public var accounts: Bool
    public var chips: Bool
    public var groupUpdates: Bool
    public var linkedComputers: Bool
    public var subagents: Bool

    private enum Key: String, CodingKey { case many, groupEdits, groupRename, accountPins, groupSessions, sectionSessions, subStatus, pullStatus, routineProjects, sendReach, projectOrder, newParent, accounts, chips, groupUpdates, linkedComputers, subagents }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        many = (try? c.decode(Bool.self, forKey: .many)) ?? false
        groupEdits = (try? c.decode(Bool.self, forKey: .groupEdits)) ?? false
        groupRename = (try? c.decode(Bool.self, forKey: .groupRename)) ?? false
        accountPins = (try? c.decode(Bool.self, forKey: .accountPins)) ?? false
        groupSessions = (try? c.decode(Bool.self, forKey: .groupSessions)) ?? false
        sectionSessions = (try? c.decode(Bool.self, forKey: .sectionSessions)) ?? false
        subStatus = (try? c.decode(Bool.self, forKey: .subStatus)) ?? false
        pullStatus = (try? c.decode(Bool.self, forKey: .pullStatus)) ?? false
        routineProjects = (try? c.decode(Bool.self, forKey: .routineProjects)) ?? false
        sendReach = (try? c.decode(Bool.self, forKey: .sendReach)) ?? false
        projectOrder = (try? c.decode(Bool.self, forKey: .projectOrder)) ?? false
        newParent = (try? c.decode(Bool.self, forKey: .newParent)) ?? false
        accounts = (try? c.decode(Bool.self, forKey: .accounts)) ?? false
        chips = (try? c.decode(Bool.self, forKey: .chips)) ?? false
        groupUpdates = (try? c.decode(Bool.self, forKey: .groupUpdates)) ?? false
        linkedComputers = (try? c.decode(Bool.self, forKey: .linkedComputers)) ?? false
        subagents = (try? c.decode(Bool.self, forKey: .subagents)) ?? false
    }
    public init(many: Bool = false, groupEdits: Bool = false, groupRename: Bool = false, accountPins: Bool = false,
                groupSessions: Bool = false, sectionSessions: Bool = false, subStatus: Bool = false, pullStatus: Bool = false, routineProjects: Bool = false, sendReach: Bool = false,
                projectOrder: Bool = false, newParent: Bool = false, accounts: Bool = false, chips: Bool = false, groupUpdates: Bool = false, linkedComputers: Bool = false, subagents: Bool = false) {
        (self.many, self.groupEdits, self.groupRename, self.accountPins) = (many, groupEdits, groupRename, accountPins)
        (self.groupSessions, self.sectionSessions, self.subStatus, self.pullStatus) = (groupSessions, sectionSessions, subStatus, pullStatus)
        (self.routineProjects, self.sendReach) = (routineProjects, sendReach)
        (self.projectOrder, self.newParent, self.accounts, self.chips, self.groupUpdates) = (projectOrder, newParent, accounts, chips, groupUpdates)
        self.linkedComputers = linkedComputers
        self.subagents = subagents
    }
}

public struct RoutineRuns: Hashable, Sendable, Identifiable, Decodable {
    public var id: String { name }
    public var name: String
    public var title: String?
    /// The sub-heading this routine sits under in Routines, if any.
    public var heading: String?
    public var latest: SessionRow?
    public var earlier: [SessionRow]

    private enum Key: String, CodingKey { case name, title, heading, latest, earlier }
    public init(name: String, title: String? = nil, heading: String? = nil, latest: SessionRow? = nil, earlier: [SessionRow] = []) {
        (self.name, self.title, self.heading, self.latest, self.earlier) = (name, title, heading, latest, earlier)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        name = try c.decode(String.self, forKey: .name)
        title = try? c.decode(String.self, forKey: .title)
        heading = try? c.decode(String.self, forKey: .heading)
        latest = try? c.decode(SessionRow.self, forKey: .latest)
        earlier = lossy(c, .earlier)
    }
}

/// The body of `api/sessions`: every list the server keeps, each row once in the list it belongs to.
public struct SessionIndex: Hashable, Sendable, Decodable {
    public var station: String
    public var problem: String?
    public var projects: [SessionProject]
    public var pinned: [SessionRow]
    public var groups: [SessionGroup]
    public var routines: [RoutineRuns]
    public var started: [SessionRow]
    public var ungrouped: [SessionRow]
    public var other: [SessionRow]
    public var sections: [SectionEntry]
    public var features: SessionFeatures?
    /// The project each routine belongs to, by routine id. A server without routine projects sends none, which reads as an empty map.
    public var routineProjects: [String: String]
    /// How many chips wait across every session. A server without the Chips page sends none, which reads as 0.
    public var chipCount: Int

    private enum Key: String, CodingKey { case station, problem, projects, pinned, groups, routines, started, ungrouped, other, sections, features, routineProjects, chipCount }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        station = (try? c.decode(String.self, forKey: .station)) ?? ""
        problem = try? c.decode(String.self, forKey: .problem)
        projects = lossy(c, .projects)
        pinned = lossy(c, .pinned)
        groups = lossy(c, .groups)
        routines = lossy(c, .routines)
        started = lossy(c, .started)
        ungrouped = lossy(c, .ungrouped)
        other = lossy(c, .other)
        sections = lossy(c, .sections)
        features = try? c.decode(SessionFeatures.self, forKey: .features)
        routineProjects = (try? c.decode([String: String].self, forKey: .routineProjects)) ?? [:]
        chipCount = max(0, c.count(.chipCount) ?? 0)
    }

    public init(station: String = "", problem: String? = nil, projects: [SessionProject] = [], pinned: [SessionRow] = [], groups: [SessionGroup] = [], routines: [RoutineRuns] = [],
                started: [SessionRow] = [], ungrouped: [SessionRow] = [], other: [SessionRow] = [], sections: [SectionEntry] = [], features: SessionFeatures? = nil, routineProjects: [String: String] = [:], chipCount: Int = 0) {
        (self.station, self.problem, self.projects, self.pinned, self.groups, self.routines) = (station, problem, projects, pinned, groups, routines)
        (self.started, self.ungrouped, self.other, self.sections, self.features) = (started, ungrouped, other, sections, features)
        (self.routineProjects, self.chipCount) = (routineProjects, chipCount)
    }

    /// Every session once, children included, newest first. The plain list reads this. Groups, pins and routines read the lists above.
    public var rows: [SessionRow] {
        var seen = Set<String>()
        var all: [SessionRow] = []
        func collect(_ row: SessionRow) {
            guard seen.insert(row.id).inserted else { return }
            all.append(row)
            row.children.forEach(collect)
        }
        pinned.forEach(collect)
        groups.forEach { $0.sessions.forEach(collect) }
        routines.forEach { run in ([run.latest].compactMap { $0 } + run.earlier).forEach(collect) }
        (started + ungrouped + other).forEach(collect)
        let when = { (row: SessionRow) in row.sortAt ?? row.lastActivityAt ?? .distantPast }
        // Newest first, and rows with the same time keep the order the server listed them in.
        return all.enumerated().sorted { a, b in when(a.element) != when(b.element) ? when(a.element) > when(b.element) : a.offset < b.offset }.map(\.element)
    }
}
