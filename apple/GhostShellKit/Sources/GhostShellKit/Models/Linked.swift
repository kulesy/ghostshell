import Foundation

// NOTE: [29 Dec 2026] EK - These mirror the linked computer fields server.mjs sends: `remote` on a row, a project's `runsOn`,
// `api/computers` and a refused start. A card's `remote` comes from `entry` in lib/cards.mjs.

/// The other computer a session runs on. All that is known of the session here is that computer, its claude.ai address and any cards it sent.
public struct RemoteHost: Hashable, Sendable, Decodable {
    public var url: String
    public var computer: String
    /// What its waiting cards ask, or nil while none waits.
    public var waits: String?
    /// False for a session whose cards stay on claude.ai.
    public var cards: Bool

    private enum Key: String, CodingKey { case url, computer, waits, cards }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        url = c.value(.url) ?? ""
        computer = c.value(.computer) ?? ""
        waits = c.value(.waits)
        cards = c.value(.cards) ?? true
    }
    public init(url: String, computer: String, waits: String? = nil, cards: Bool = true) {
        (self.url, self.computer, self.waits, self.cards) = (url, computer, waits, cards)
    }
}

/// A computer a project's new sessions can run on.
public struct LinkedComputer: Hashable, Sendable, Identifiable, Decodable {
    public var id: String
    public var name: String
    public var folder: String
    public var account: String?

    private enum Key: String, CodingKey { case id, name, folder, account }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        folder = c.value(.folder) ?? ""
        account = c.value(.account)
    }
    public init(id: String, name: String, folder: String = "", account: String? = nil) {
        (self.id, self.name, self.folder, self.account) = (id, name, folder, account)
    }
}

/// The body of `api/computers`: the computers online now, and each account that could not be asked.
public struct ComputerList: Hashable, Sendable, Decodable {
    public struct Failure: Hashable, Sendable, Decodable {
        public var account: String?
        public var error: String

        private enum Key: String, CodingKey { case account, error }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            account = c.value(.account)
            error = c.value(.error) ?? ""
        }
        public init(account: String? = nil, error: String) { (self.account, self.error) = (account, error) }
    }

    public var computers: [LinkedComputer]
    public var failed: [Failure]

    private enum Key: String, CodingKey { case computers, failed }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        computers = c.list(.computers)
        failed = c.list(.failed)
    }
    public init(computers: [LinkedComputer] = [], failed: [Failure] = []) { (self.computers, self.failed) = (computers, failed) }
}

/// What the server says of a start whose computer is offline: where it would start on this Mac, or why it cannot.
public struct OfflineStart: Hashable, Sendable, Decodable {
    public var computer: String
    public var folder: String
    public var account: String?
    public var accountCard: ChipAccountCard?
    public var cannot: String?

    private enum Key: String, CodingKey { case computer, folder, account, accountCard, cannot }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        computer = try c.decode(String.self, forKey: .computer)
        folder = c.value(.folder) ?? ""
        account = c.value(.account)
        accountCard = c.value(.accountCard)
        cannot = c.value(.cannot)
    }
    public init(computer: String, folder: String = "", account: String? = nil, accountCard: ChipAccountCard? = nil, cannot: String? = nil) {
        (self.computer, self.folder, self.account, self.accountCard, self.cannot) = (computer, folder, account, accountCard, cannot)
    }
}

/// A start the server refused because of where it would run. Any other refusal stays a `GhostShellError`.
public struct StartRefusal: Error, LocalizedError, Equatable, Sendable {
    public var message: String
    /// The computer is offline, so this Mac is offered in its place.
    public var offline: OfflineStart?
    /// The project now starts somewhere else than the request said, so what named it is drawn again.
    public var moved: Bool
    public var errorDescription: String? { message }

    public init(message: String, offline: OfflineStart? = nil, moved: Bool = false) {
        (self.message, self.offline, self.moved) = (message, offline, moved)
    }

    private struct Asked: Decodable { var offline: OfflineStart?; var moved: Bool? }

    /// The refusal as one of these when its body asks something back, with the server's words as `refused` cleaned them.
    static func reading(_ body: Data, else refused: GhostShellError) -> Error {
        guard case .refused(_, let message, _, _) = refused, let asked = try? JSONDecoder().decode(Asked.self, from: body),
              asked.offline != nil || asked.moved == true else { return refused }
        return StartRefusal(message: message, offline: asked.offline, moved: asked.moved == true)
    }
}

/// Where a start says it runs, so the server can refuse it when the project has moved since the screen was drawn.
public enum StartPlace: Hashable, Sendable {
    case mac
    case computer(String)

    public init(computer: String?) { self = computer.map(StartPlace.computer) ?? .mac }

    /// How long a start waits for its reply. A computer is looked for, sent the start and then heard from, which takes the server well over a minute at most.
    var startTimeout: TimeInterval? { self == .mac ? nil : 150 }
}

// NOTE: [29 Dec 2026] EK - `confirmComputer` is the computer's name, or an explicit null for this Mac. The server checks nothing when the key
// is missing (computerRefusal in server.mjs), so a nil `StartPlace?` and `.mac` must not encode alike.
extension StartPlace: Encodable {
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if case .computer(let name) = self { try c.encode(name) } else { try c.encodeNil() }
    }
}
