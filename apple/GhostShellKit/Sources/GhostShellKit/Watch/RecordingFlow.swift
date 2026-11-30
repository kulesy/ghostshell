import Foundation
import Observation

/// The microphone, as the watch has it.
@MainActor
public protocol RecordingEngine {
    /// True once the microphone is allowed, false once refused, nil until asked.
    var micAllowed: Bool? { get }
    func requestMic() async -> Bool
    func start(to url: URL) throws
    /// Stops and keeps the file.
    func stop()
    /// Stops and leaves no file.
    func discard()
}

/// The link to the iPhone, as the watch has it. Sending queues the file, and the system carries it when it can.
public protocol RecordingTransport: Sendable {
    var isReachable: Bool { get }
    /// False when the file could not be queued, such as before the link is active.
    func send(file: URL, id: String) -> Bool
    func cancel(id: String)
    /// The ids still queued or on their way.
    func outstanding() -> Set<String>
}

/// What the watch's record screen does. It records when the app opens, takes Done with a few seconds to undo, and sends only when that time runs out or the app leaves the screen.
/// Nothing leaves the watch before then, so Undo and Cancel have nothing to take back.
@Observable @MainActor
public final class RecordingFlow {
    public enum Notice: Equatable, Sendable {
        case sent(String)
        /// Committed, and the iPhone was not in reach.
        case kept
        case empty
        case unreadable
        case cancelled
        case couldNotRecord
    }

    public enum Screen: Equatable, Sendable {
        case starting
        case recording(since: Date)
        case countdown(until: Date)
        /// No inbox chosen on the iPhone.
        case noInbox
        /// The iPhone cannot turn speech into text.
        case speechOff
        case micRefused
        /// The inbox waits on a card. Answer it first.
        case inboxWaiting(RecordingInbox)
        case notice(Notice)
        case ready
    }

    private enum Phase {
        case idle, starting
        case recording(id: String, since: Date)
        case countdown(id: String, seconds: Int, until: Date)
        case finished(Notice)
    }

    private static let contextKey = "watchContext"

    public private(set) var context: WatchContext?
    public private(set) var kept: [KeptRecording]
    /// The clock the screen reads. `tick` moves it, so a screen that shows a time redraws.
    public private(set) var now: Date
    private var micRefused = false
    private var waitingRows: [WatchRow] = []
    private var phase = Phase.idle

    private let engine: any RecordingEngine
    private let transport: any RecordingTransport
    private let box: WatchRecordingBox
    private let store: any WatchStore
    private let clock: @MainActor () -> Date
    private let undoSeconds: Int

    public init(engine: any RecordingEngine, transport: any RecordingTransport, box: WatchRecordingBox, store: any WatchStore, undoSeconds: Int = 4,
                clock: @escaping @MainActor () -> Date = { Date() }) {
        (self.engine, self.transport, self.box, self.store, self.undoSeconds, self.clock) = (engine, transport, box, store, undoSeconds, clock)
        kept = box.recordings
        now = clock()
        context = store.data(forKey: Self.contextKey).flatMap { try? JSONDecoder().decode(WatchContext.self, from: $0) }
    }

    // MARK: What the screen shows

    public var screen: Screen {
        switch phase {
        case .starting: return .starting
        case .recording(_, let since): return .recording(since: since)
        case .countdown(_, _, let until): return .countdown(until: until)
        case .idle, .finished:
            if let blocked { return blocked }
            if case .finished(let notice) = phase { return .notice(notice) }
            return .ready
        }
    }

    private var blocked: Screen? {
        guard let inbox = context?.inbox else { return .noInbox }
        if context?.speechReady != true { return .speechOff }
        if micRefused { return .micRefused }
        if waitingRows.contains(where: { $0.id == inbox.id && $0.dot == .awaiting }) { return .inboxWaiting(inbox) }
        return nil
    }

    public var inboxTitle: String { context?.inbox?.title ?? "your inbox" }

    /// The sessions waiting on the owner, from the list the watch already polls. The inbox among them blocks a new recording.
    public func noteWaiting(_ rows: [WatchRow]) { waitingRows = rows }

    // MARK: Recording

    /// Starts recording unless one is running, a countdown is, or something blocks it. Opening the app and coming back from the background both call this.
    public func begin() async {
        switch phase {
        case .idle, .finished: break
        case .starting, .recording, .countdown: return
        }
        micRefused = engine.micAllowed == false
        if let blocked, blocked != .micRefused { return }
        phase = .starting
        box.sweep()
        var allowed = engine.micAllowed
        if allowed == nil { allowed = await engine.requestMic() }
        micRefused = allowed != true
        guard !micRefused else { phase = .idle; return }
        let id = UUID().uuidString
        do {
            try engine.start(to: box.url(for: id))
            phase = .recording(id: id, since: clock())
        } catch {
            engine.discard()
            phase = .finished(.couldNotRecord)
        }
        now = clock()
    }

    /// Done: stops recording and starts the countdown.
    public func done() {
        guard case .recording(let id, let since) = phase else { return }
        engine.stop()
        let ended = clock()
        phase = .countdown(id: id, seconds: max(0, Int(ended.timeIntervalSince(since))), until: ended.addingTimeInterval(TimeInterval(undoSeconds)))
        now = ended
    }

    /// Undo in the countdown. The file is deleted and nothing is sent.
    public func undo() {
        guard case .countdown(let id, _, _) = phase else { return }
        try? FileManager.default.removeItem(at: box.url(for: id))
        phase = .finished(.cancelled)
    }

    /// Cancel while recording. The file is deleted and nothing is sent.
    public func cancel() {
        guard case .recording(let id, _) = phase else { return }
        engine.discard()
        try? FileManager.default.removeItem(at: box.url(for: id))
        phase = .finished(.cancelled)
    }

    /// Called a few times a second while the screen is up: stops a recording at the longest allowed and sends when the countdown ends.
    public func tick() {
        now = clock()
        switch phase {
        case .recording(_, let since) where now.timeIntervalSince(since) >= TimeInterval(WatchRelay.maxRecordingSeconds): done()
        case .countdown(let id, let seconds, let until) where now >= until: commit(id, seconds)
        default: break
        }
    }

    /// The app left the screen. A recording goes on, because the app records in the background, and a countdown ends at once so the recording is not lost.
    public func enteredBackground() {
        if case .countdown(let id, let seconds, _) = phase { commit(id, seconds) }
    }

    private func commit(_ id: String, _ seconds: Int) {
        let file = box.url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { phase = .finished(.couldNotRecord); return }
        box.keep(id: id, seconds: seconds, now: clock())
        let reachable = transport.isReachable
        _ = transport.send(file: file, id: id)
        phase = .finished(reachable ? .sent(inboxTitle) : .kept)
        kept = box.recordings
    }

    // MARK: From the iPhone

    public func handle(_ event: RecordingEvent) {
        switch event {
        case .context(let received):
            context = received
            store.save(try? JSONEncoder().encode(received), forKey: Self.contextKey)
        case .activated:
            resend()
        case .transferred(let id):
            box.markTransferred(id)
        case .result(let result):
            box.remove(result.id)
            switch phase {
            case .idle, .finished:
                phase = .finished(result.outcome == .delivered ? .sent(result.inbox ?? inboxTitle) : result.outcome == .empty ? .empty : .unreadable)
            case .starting, .recording, .countdown: break
            }
        }
        kept = box.recordings
    }

    /// Takes a recording back before the iPhone has it. Once it has the file only the iPhone can finish it.
    public func discard(_ id: String) {
        guard let recording = kept.first(where: { $0.id == id }), !recording.transferred else { return }
        transport.cancel(id: id)
        box.remove(id)
        kept = box.recordings
    }

    /// Sends again any committed recording the link no longer holds, such as one queued before the link was active.
    private func resend() {
        let queued = transport.outstanding()
        for recording in box.recordings where !recording.transferred && !queued.contains(recording.id) {
            _ = transport.send(file: box.url(for: recording.id), id: recording.id)
        }
    }
}
