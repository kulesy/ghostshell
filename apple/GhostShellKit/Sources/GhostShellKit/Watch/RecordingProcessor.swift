import Foundation

/// Speech to text on the iPhone. An implementation must recognise on the device and refuse otherwise, never falling back to a server.
public protocol RecordingTranscriber: Sendable {
    /// True when speech is allowed and the device can recognise on its own.
    var isReady: Bool { get }
    /// Throws `RecordingHold` when it cannot, and any other error when this file failed.
    func transcribe(_ file: URL) async throws -> String
}

/// Why a recording waits instead of going.
public enum RecordingHold: Error, Equatable, Sendable {
    case speechNotAllowed
    case onDeviceUnsupported
}

/// The two calls a recording makes on the inbox session.
public protocol RecordingSessions: Sendable {
    /// Whether the session waits on a card (a question, a plan or a permission). Nil when that could not be found out, which counts as waiting.
    func hasPendingCard(sessionID: String) async -> Bool?
    /// Sends the words as a message. Throws `NoReply` when the request may have run, and any other error when it did not.
    func send(_ text: String, to sessionID: String) async throws
}

/// Turns each queued recording into one message in the inbox session. It runs on receipt, when the app becomes active, when an inbox is chosen and after a watch answer lands.
/// A recording waits, with its audio kept, until there is an inbox, speech is allowed, the phone can reach the server and the inbox is not waiting on a card.
public actor RecordingProcessor {
    private static let ledgerKey = "watchRecordingDelivered"
    private static let ledgerSize = 50
    private static let giveUpAfter = 3

    private let queue: RecordingQueue
    private let ledger: any WatchStore
    private let inbox: @Sendable () -> RecordingInbox?
    private let transcriber: any RecordingTranscriber
    private let sessions: any RecordingSessions
    private let tell: @Sendable (RecordingResult) -> Void
    private let inboxGone: @Sendable (String) -> Void
    private var running = false
    private var again = false

    /// `ledger` remembers the ids sent, so a recording that arrives twice is confirmed and not sent twice. `tell` carries each result back to the watch.
    /// `inboxGone` is told the id of an inbox the server no longer has, so the owner's choice can be cleared and the recordings wait for a new one.
    public init(queue: RecordingQueue, ledger: any WatchStore, inbox: @escaping @Sendable () -> RecordingInbox?, transcriber: any RecordingTranscriber,
                sessions: any RecordingSessions, tell: @escaping @Sendable (RecordingResult) -> Void, inboxGone: @escaping @Sendable (String) -> Void = { _ in }) {
        (self.queue, self.ledger, self.inbox, self.transcriber, self.sessions, self.tell, self.inboxGone) = (queue, ledger, inbox, transcriber, sessions, tell, inboxGone)
    }

    public func run() async {
        // A second call while one runs asks for another pass, so a trigger that lands mid-run is not lost.
        if running { again = true; return }
        running = true
        defer { running = false }
        queue.sweep()
        repeat {
            again = false
            for entry in queue.entries {
                if await handle(entry) == .hold { break }
            }
        } while again
    }

    private enum Step { case next, hold }

    private func handle(_ entry: RecordingQueue.Entry) async -> Step {
        let id = entry.id
        if delivered().contains(id) {
            queue.finish(id)
            tell(RecordingResult(id: id, outcome: .delivered))
            return .next
        }
        guard let inbox = inbox() else { return .hold }
        let file = queue.url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else {
            queue.finish(id)
            tell(RecordingResult(id: id, outcome: .failed))
            return .next
        }
        let text: String
        do {
            text = try await transcriber.transcribe(file)
        } catch is RecordingHold {
            return .hold
        } catch {
            if queue.noteFailure(id) >= Self.giveUpAfter {
                queue.finish(id)
                tell(RecordingResult(id: id, outcome: .failed))
            }
            return .next
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            queue.finish(id)
            tell(RecordingResult(id: id, outcome: .empty))
            return .next
        }
        // A message sent while a card is pending waits behind it and never answers it, so a recording never goes to a session that has one.
        guard await sessions.hasPendingCard(sessionID: inbox.id) == false else { return .hold }
        do {
            try await sessions.send(String(clean.prefix(WatchRelay.maxRecordingCharacters)), to: inbox.id)
        } catch is NoReply {
            // The server may have run the prompt, and a second send would repeat it, so this counts as delivered.
        } catch {
            if Self.sessionIsGone(error) { inboxGone(inbox.id) }
            return .hold
        }
        remember(id)
        queue.finish(id)
        tell(RecordingResult(id: id, outcome: .delivered, inbox: inbox.title))
        return .next
    }

    // The server answers 404 for a session it has no row for. A 410 is treated the same, though the server does not send one today.
    private static func sessionIsGone(_ error: Error) -> Bool {
        switch error as? GhostShellError {
        case .refused(let status, _, _, _)?, .server(let status)?: status == 404 || status == 410
        default: false
        }
    }

    private func delivered() -> [String] { ledger.data(forKey: Self.ledgerKey).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] }

    private func remember(_ id: String) {
        ledger.save(try? JSONEncoder().encode(Array((delivered() + [id]).suffix(Self.ledgerSize))), forKey: Self.ledgerKey)
    }
}

/// The inbox calls on the iPhone's own client. It reads the status the way `WatchRelayHandler` does, and a signed-out phone holds the recording.
/// A send that got no answer throws `NoReply`, and the processor counts it as sent.
public struct ClientRecordingSessions: RecordingSessions {
    private let client: @Sendable () async -> GhostShellClient?
    private let statusTimeout: Duration

    public init(statusTimeout: Duration = .seconds(6), client: @escaping @Sendable () async -> GhostShellClient?) {
        (self.client, self.statusTimeout) = (client, statusTimeout)
    }

    public func hasPendingCard(sessionID: String) async -> Bool? {
        guard let client = await client(), let status = await WatchRelayHandler.firstStatus(client, sessionID, timeout: statusTimeout) else { return nil }
        return !status.pending.isEmpty
    }

    public func send(_ text: String, to sessionID: String) async throws {
        guard let client = await client() else { throw GhostShellError.signedOut }
        _ = try await client.sendPrompt(sessionID: sessionID, text: text, mode: nil, mayHaveLanded: true)
    }
}
