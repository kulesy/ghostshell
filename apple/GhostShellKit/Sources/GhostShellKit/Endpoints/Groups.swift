import Foundation

// NOTE: [8 Nov 2026] EK - These types mirror what the `summariesApi`, `pullsApi`, chip and group-session handlers in server.mjs send. Nothing there names this file, so check both when either moves.
// Decoding is lenient, so a field the server renames is dropped with no error and reads as empty.

/// One thing a session waits on: a tool to approve, or a question to answer.
public struct PendingLine: Hashable, Sendable, Decodable {
    public var tool: String
    public var summary: String
    private enum Key: String, CodingKey { case tool, summary }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        tool = c.value(.tool) ?? ""
        summary = c.value(.summary) ?? ""
    }
    public init(tool: String, summary: String) { (self.tool, self.summary) = (tool, summary) }
}

/// What the server heard of one session: its latest line, what it asks of the owner, and what it waits on.
public struct SessionSummary: Hashable, Sendable, Decodable {
    public var line: String
    /// Nil from a server that does not send `ask`. A current one sends an empty string for none.
    public var ask: String?
    public var at: Date?
    public var pending: [PendingLine]
    /// The full latest reply, only when asked for with detail.
    public var reply: String?

    private enum Key: String, CodingKey { case line, ask, at, pending, reply }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        line = c.value(.line) ?? ""
        ask = c.value(.ask)
        at = c.millis(.at)
        pending = c.list(.pending)
        reply = c.value(.reply)
    }
    public init(line: String = "", ask: String? = "", at: Date? = nil, pending: [PendingLine] = [], reply: String? = nil) {
        (self.line, self.ask, self.at, self.pending, self.reply) = (line, ask, at, pending, reply)
    }
}

/// A pull request a session made or was asked to look at, as lib/pulls.mjs answers.
public struct PullStatus: Hashable, Sendable, Decodable {
    public var kind: String
    public var url: String
    public var title: String
    public var repo: String
    public var number: Int
    /// open, draft, merged or closed.
    public var state: String
    /// Nil when the server does not know who the viewer is.
    public var mine: Bool?
    public var asked: Bool
    public var requested: Int
    public var review: String
    public var checks: String
    public var conflicts: Bool
    public var clean: Bool
    public var threads: Int?
    /// Why a closed issue closed: completed, not_planned or duplicate. Nil for a pull request.
    public var reason: String?

    private enum Key: String, CodingKey { case kind, url, title, repo, number, state, mine, asked, requested, review, checks, conflicts, clean, threads, reason }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        kind = c.value(.kind) ?? "pull"
        url = c.value(.url) ?? ""
        title = c.value(.title) ?? ""
        repo = c.value(.repo) ?? ""
        number = c.count(.number) ?? 0
        state = c.value(.state) ?? "open"
        mine = c.value(.mine)
        asked = c.value(.asked) ?? false
        requested = c.count(.requested) ?? 0
        review = c.value(.review) ?? ""
        checks = c.value(.checks) ?? "none"
        conflicts = c.value(.conflicts) ?? false
        clean = c.value(.clean) ?? false
        threads = c.count(.threads)
        reason = c.value(.reason)
    }
    public init(url: String, state: String = "open", number: Int = 1, title: String = "", repo: String = "", mine: Bool? = true, asked: Bool = false, requested: Int = 0,
                review: String = "", checks: String = "none", conflicts: Bool = false, clean: Bool = true, threads: Int? = nil, kind: String = "pull", reason: String? = nil) {
        (self.kind, self.reason) = (kind, reason)
        (self.url, self.title, self.repo, self.number, self.state, self.mine, self.asked) = (url, title, repo, number, state, mine, asked)
        (self.requested, self.review, self.checks, self.conflicts, self.clean, self.threads) = (requested, review, checks, conflicts, clean, threads)
    }
}

public struct PullAnswer: Hashable, Sendable, Decodable {
    public var pulls: [String: [PullStatus]]
    /// True while the server is still reading GitHub for some of them, so the caller asks again soon.
    public var settling: Bool
    private enum Key: String, CodingKey { case pulls, settling }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let raw = (try? c.decode([String: [Lossy<PullStatus>]].self, forKey: .pulls)) ?? [:]
        pulls = raw.mapValues { $0.compactMap(\.value) }
        settling = c.value(.settling) ?? false
    }
    public init(pulls: [String: [PullStatus]] = [:], settling: Bool = false) { (self.pulls, self.settling) = (pulls, settling) }
}

/// The status of the pull requests and issues a reply links to, by address.
public struct LinkAnswer: Hashable, Sendable, Decodable {
    public var links: [String: PullStatus]
    public var settling: Bool
    private enum Key: String, CodingKey { case links, settling }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let raw = (try? c.decode([String: Lossy<PullStatus>].self, forKey: .links)) ?? [:]
        links = raw.compactMapValues(\.value)
        settling = c.value(.settling) ?? false
    }
    public init(links: [String: PullStatus] = [:], settling: Bool = false) { (self.links, self.settling) = (links, settling) }
}

public enum ChipStatus: Hashable, Sendable, ServerWord {
    case open, started, dismissed
    case other(String)
    public init(word: String) {
        self = switch word { case "open": .open; case "started": .started; case "dismissed": .dismissed; default: .other(word) }
    }
}

/// What an open chip's card says about the account, which the server works out for the place the chip opens in. `choices` holds what each listed account would give.
public struct ChipAccountCard: Hashable, Sendable, Decodable {
    public struct Choice: Hashable, Sendable, Decodable {
        public var account: String?
        public var spill: String?
        public init(account: String? = nil, spill: String? = nil) { (self.account, self.spill) = (account, spill) }
        private enum Key: String, CodingKey { case account, spill }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            account = c.value(.account)
            spill = c.value(.spill)
        }
    }

    public var account: String?
    /// Where the account comes from: `active`, `session`, `group`, `project` or another word the server sends.
    public var from: String
    public var fromName: String?
    public var spill: String?
    public var overflow: String?
    /// The server's words for a pin that cannot start a session, when it sends them.
    public var blocked: String?
    public var choices: [String: Choice]

    private enum Key: String, CodingKey { case account, from, fromName, spill, overflow, blocked, choices }
    private enum BlockedKey: String, CodingKey { case message }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        account = c.value(.account)
        from = c.value(.from) ?? "active"
        fromName = c.value(.fromName)
        spill = c.value(.spill)
        overflow = c.value(.overflow)
        blocked = (try? c.nestedContainer(keyedBy: BlockedKey.self, forKey: .blocked)).flatMap { $0.value(.message) }
        choices = c.value(.choices) ?? [:]
    }
    public init(account: String?, from: String = "active", fromName: String? = nil, spill: String? = nil, overflow: String? = nil, blocked: String? = nil, choices: [String: Choice] = [:]) {
        (self.account, self.from, self.fromName, self.spill, self.overflow, self.blocked, self.choices) = (account, from, fromName, spill, overflow, blocked, choices)
    }
}

/// A "start a session" card a chat made, and what became of it.
public struct ChipRecord: Hashable, Sendable, Decodable {
    public var toolUseId: String
    public var sessionId: String
    public var title: String
    public var tldr: String
    public var status: ChipStatus
    public var startedId: String?
    /// Where the session opens, worded by the server, e.g. "Opens in Billing".
    public var opensIn: String?
    public var group: String?
    public var cwd: String?
    public var model: String?
    public var effort: String?
    public var prompt: String
    /// The account the chip names, which the card follows before the pins. Never read from the tool's input.
    public var account: String?
    /// Present on an open chip when the server lists more than one account.
    public var accountCard: ChipAccountCard?
    /// The linked computer an open chip starts on, or the one a started chip ran on.
    public var computer: String?
    /// Only in the list of every session's chips: when the chip was made, and the chat that made it (or that the chat is gone).
    public var at: Date?
    public var makerTitle: String?
    public var makerGone: Bool

    private enum Key: String, CodingKey { case toolUseId, sessionId, title, tldr, status, startedId, opensIn, group, cwd, model, effort, prompt, account, accountCard, computer, at, makerTitle, makerGone }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        toolUseId = try c.decode(String.self, forKey: .toolUseId)
        sessionId = c.value(.sessionId) ?? ""
        title = c.value(.title) ?? ""
        tldr = c.value(.tldr) ?? ""
        status = c.value(.status) ?? .open
        startedId = c.value(.startedId)
        opensIn = c.value(.opensIn)
        group = c.value(.group)
        cwd = c.value(.cwd)
        model = c.value(.model)
        effort = c.value(.effort)
        prompt = c.value(.prompt) ?? ""
        account = c.value(.account)
        accountCard = c.value(.accountCard)
        computer = c.value(.computer)
        at = c.millis(.at)
        makerTitle = c.value(.makerTitle)
        makerGone = c.value(.makerGone) ?? false
    }
    public init(toolUseId: String, sessionId: String = "", title: String = "", tldr: String = "", status: ChipStatus = .open, startedId: String? = nil, opensIn: String? = nil,
                group: String? = nil, cwd: String? = nil, model: String? = nil, effort: String? = nil, prompt: String = "", account: String? = nil, accountCard: ChipAccountCard? = nil,
                at: Date? = nil, makerTitle: String? = nil, makerGone: Bool = false, computer: String? = nil) {
        (self.account, self.accountCard, self.at, self.makerTitle, self.makerGone, self.computer) = (account, accountCard, at, makerTitle, makerGone, computer)
        (self.toolUseId, self.sessionId, self.title, self.tldr, self.status, self.startedId) = (toolUseId, sessionId, title, tldr, status, startedId)
        (self.opensIn, self.group, self.cwd, self.model, self.effort, self.prompt) = (opensIn, group, cwd, model, effort, prompt)
    }
}

/// What a chip's Start or Dismiss changed. `id` is the new session's, for a start.
public struct ChipResult: Hashable, Sendable, Decodable {
    public var id: String?
    public var chip: ChipRecord?
    private enum Key: String, CodingKey { case id, chip }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = c.value(.id)
        chip = c.value(.chip)
    }
}

/// The chips of a chat, and the account words for a chip the server has not stored, which is open and starts where its chat's place says.
public struct ChipList: Hashable, Sendable {
    public var chips: [ChipRecord]
    public var accountDefault: ChipAccountCard?
    /// The linked computer a chip the server has not stored starts on.
    public var computerDefault: String?
    public init(chips: [ChipRecord] = [], accountDefault: ChipAccountCard? = nil, computerDefault: String? = nil) {
        (self.chips, self.accountDefault, self.computerDefault) = (chips, accountDefault, computerDefault)
    }
}

/// What a card's Start posts for the account: `account` is the one the card named (nil follows the pins and is sent as null), `confirmAccount` the one it showed.
public struct ChipAccountPost: Hashable, Sendable {
    public var account: String?
    public var confirmAccount: String
    public init(account: String?, confirmAccount: String) { (self.account, self.confirmAccount) = (account, confirmAccount) }
}

/// The fields of a chip the web page sends back with Start or Dismiss. `cwd` is the folder the card named, if any, and `folder` the folder it showed, which the server checks.
public struct ChipRequest: Hashable, Sendable {
    public var sessionID: String
    public var toolUseID: String
    public var title: String
    public var tldr: String
    public var prompt: String
    public var cwd: String?
    public var folder: String
    public var model: String?
    public var effort: String?
    /// Only Start of a card that showed an account line sends it.
    public var account: ChipAccountPost?
    /// Where the card said it starts, and `here` to take a linked computer's chip on this Mac instead.
    public var on: StartPlace?
    public var here: Bool

    public init(sessionID: String, toolUseID: String, title: String, tldr: String, prompt: String, cwd: String?, folder: String, model: String? = nil, effort: String? = nil, account: ChipAccountPost? = nil,
                on: StartPlace? = nil, here: Bool = false) {
        (self.sessionID, self.toolUseID, self.title, self.tldr, self.prompt, self.cwd, self.folder) = (sessionID, toolUseID, title, tldr, prompt, cwd, folder)
        (self.model, self.effort, self.account, self.on, self.here) = (model, effort, account, on, here)
    }
}

private struct SummariesReply: Decodable, Sendable {
    var summaries: [String: SessionSummary]
    private enum Key: String, CodingKey { case summaries }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let raw = (try? c.decode([String: Lossy<SessionSummary>].self, forKey: .summaries)) ?? [:]
        summaries = raw.compactMapValues(\.value)
    }
}

private struct ChipsReply: Decodable, Sendable {
    var chips: [ChipRecord]
    var accountDefault: ChipAccountCard?
    var computerDefault: String?
    private enum Key: String, CodingKey { case chips, accountDefault, computerDefault }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        chips = c.list(.chips)
        accountDefault = c.value(.accountDefault)
        computerDefault = c.value(.computerDefault)
    }
}

private struct BookedSession: Decodable, Sendable { var id: String }
private struct ChipBody: Encodable, Sendable {
    var sessionId, toolUseId, title, tldr, prompt, confirmCwd: String
    var cwd, model, effort: String?
    var account: ChipAccountPost?
    var confirmComputer: StartPlace?
    var here: Bool

    private enum Key: String, CodingKey { case sessionId, toolUseId, title, tldr, prompt, confirmCwd, cwd, model, effort, account, confirmAccount, confirmComputer, here }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(sessionId, forKey: .sessionId)
        try c.encode(toolUseId, forKey: .toolUseId)
        try c.encode(title, forKey: .title)
        try c.encode(tldr, forKey: .tldr)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(confirmCwd, forKey: .confirmCwd)
        try c.encodeIfPresent(cwd, forKey: .cwd)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encodeIfPresent(confirmComputer, forKey: .confirmComputer)
        if here { try c.encode(here, forKey: .here) }
        if let account {
            // A null account follows the pins, and the server tells it from a missing one, so the key is always sent.
            if let named = account.account { try c.encode(named, forKey: .account) } else { try c.encodeNil(forKey: .account) }
            try c.encode(account.confirmAccount, forKey: .confirmAccount)
        }
    }
}
private struct ReplyBody: Encodable, Sendable { var text: String }

extension GhostShellClient {
    /// Opens (or finds) the chat of a group or a section, and gives its session id. `id` is a group id or a section id such as `pinned`.
    public func groupSession(_ id: String) async throws -> String {
        let booked: BookedSession = try await post("api/groups/\(try pathID(id))/session", json: Empty())
        return booked.id
    }

    /// What the server heard of each session. The server answers at most 60 ids at once, so a longer list is asked for in batches.
    public func summaries(ids: [String], detail: Bool = false) async throws -> [String: SessionSummary] {
        var found: [String: SessionSummary] = [:]
        for batch in GroupRules.batches(ids) {
            let reply: SummariesReply = try await get("api/summaries", query: [URLQueryItem(name: "ids", value: try batch.map(pathID).joined(separator: ","))] + (detail ? [URLQueryItem(name: "detail", value: "1")] : []))
            found.merge(reply.summaries) { _, new in new }
        }
        return found
    }

    /// The pull requests of each session. `settling` is true while the server is still reading GitHub for some of them.
    public func pulls(ids: [String]) async throws -> PullAnswer {
        var answer = PullAnswer()
        for batch in GroupRules.batches(ids) {
            let reply: PullAnswer = try await get("api/pulls", query: [URLQueryItem(name: "ids", value: try batch.map(pathID).joined(separator: ","))])
            answer.pulls.merge(reply.pulls) { _, new in new }
            answer.settling = answer.settling || reply.settling
        }
        return answer
    }

    /// The status of each link, which the server reads for at most 40 addresses at a time.
    public func links(_ urls: [String]) async throws -> LinkAnswer {
        try await get("api/links", query: urls.map { URLQueryItem(name: "url", value: $0) })
    }

    public func chips(sessionID: String) async throws -> [ChipRecord] { try await chipList(sessionID: sessionID).chips }

    /// Every session's open chips, newest first, from `GET /api/chips`.
    public func waitingChips() async throws -> [ChipRecord] {
        let reply: ChipsReply = try await get("api/chips", keepsWords: true)
        return reply.chips
    }

    public func chipList(sessionID: String) async throws -> ChipList {
        let reply: ChipsReply = try await get("api/sessions/\(try pathID(sessionID))/chips")
        return ChipList(chips: reply.chips, accountDefault: reply.accountDefault, computerDefault: reply.computerDefault)
    }

    /// Starts the session a chip offers. A refusal with "already started" or "already dismissed" means another screen settled it first.
    /// A refusal over where it would start throws `StartRefusal`.
    public func startChip(_ chip: ChipRequest) async throws -> ChipResult {
        try decode(try await startData("api/chips/start", json: body(chip), timeout: chip.on?.startTimeout))
    }

    public func dismissChip(_ chip: ChipRequest) async throws -> ChipResult { try await post("api/chips/dismiss", json: body(chip)) }

    // NOTE: [8 Nov 2026] EK - Folds into `sendMessage` once https://github.com/kulesy/ghostshell/pull/106 lands, which sends this same body.
    // A reply with no mode is queued behind a card the session is waiting on, so the server says nothing of that here.
    /// Sends `text` to a session as the owner's next message.
    public func sendReply(_ text: String, to sessionID: String) async throws {
        try await send("api/sessions/\(try pathID(sessionID))/send", json: ReplyBody(text: text))
    }

    private func body(_ chip: ChipRequest) throws -> ChipBody {
        ChipBody(sessionId: try pathID(chip.sessionID), toolUseId: chip.toolUseID, title: chip.title, tldr: chip.tldr, prompt: chip.prompt, confirmCwd: chip.folder,
                 cwd: chip.cwd, model: chip.model, effort: chip.effort, account: chip.account, confirmComputer: chip.on, here: chip.here)
    }
}
