#if DEBUG
import Foundation
import GhostShellKit

/// Hooks for the scripted test run, compiled into Debug builds only. `apple/scripts/watch.mjs` fails a Release build that holds one of these words.
/// Launch arguments: -GSDefaultsSuite, -GSWatchFixture (list, phone, server or signedout), -GSWatchOpen <session id> (s5 has no known state), -GSWatchOpenTitle, -GSWatchDraft <text>, -GSWatchSend 1, -GSWatchTap <option>,
/// -GSWatchRecord (recording, countdown, sent, kept, noinbox, speechoff, micrefused or question), -GSWatchPage list and -GSWatchComplication 1.
/// A fixture or a record argument swaps the microphone and the iPhone for fakes, so no state needs either.
enum DebugHooks {
    private static var args: UserDefaults { .standard }

    private static var fake: Bool { args.string(forKey: "GSWatchFixture") != nil || args.string(forKey: "GSWatchRecord") != nil }
    private static var scenario: String? { args.string(forKey: "GSWatchRecord") }

    static var page: WatchRoot.Page { args.string(forKey: "GSWatchPage") == "list" ? .list : .record }

    /// Shows the complication gallery in place of the app.
    static var complications: Bool { args.bool(forKey: "GSWatchComplication") }

    /// The time every fake recording screen shows, so a screenshot repeats.
    @MainActor private static var now = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor static func wiring() -> Wiring {
        let defaults = args.string(forKey: "GSDefaultsSuite").flatMap { UserDefaults(suiteName: $0) } ?? .standard
        let store = DefaultsWatchStore(defaults)
        guard fake else { return .live(store: store) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GSWatchRecordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let engine = FakeRecordingEngine(allowed: scenario == "micrefused" ? false : true)
        let transport = FakeRecordingTransport(reachable: scenario != "kept")
        let flow = RecordingFlow(engine: engine, transport: transport, box: WatchRecordingBox(store: store, directory: directory), store: store, clock: { now })
        return Wiring(model: WatchModel(relay: FixtureRelay(mode: args.string(forKey: "GSWatchFixture") ?? "list"), store: store), flow: flow, events: nil)
    }

    /// Puts the record screen in the state named by -GSWatchRecord, through the same calls the buttons make. True when the hooks own the screen, so the app does not start recording.
    @MainActor static func script(_ flow: RecordingFlow) async -> Bool {
        guard fake else { return false }
        guard let scenario else { return true }
        let question = scenario == "question"
        let inbox = RecordingInbox(id: question ? "s1" : "inbox", title: question ? "Fix the flaky upload test" : "Voice notes")
        flow.handle(.context(WatchContext(inbox: scenario == "noinbox" ? nil : inbox, speechReady: scenario != "speechoff")))
        if question { flow.noteWaiting([WatchRow(id: "s1", title: inbox.title, dot: .awaiting, line: "")]) }
        await flow.begin()
        guard ["recording", "countdown", "sent", "kept"].contains(scenario) else { return true }
        now += 42
        flow.tick()
        guard scenario != "recording" else { return true }
        flow.done()
        now += scenario == "countdown" ? 1 : 10
        flow.tick()
        return true
    }

    static var openedRow: WatchRow? {
        args.string(forKey: "GSWatchOpen").map {
            WatchRow(id: $0, title: args.string(forKey: "GSWatchOpenTitle") ?? "Fix the flaky upload test", dot: .awaiting, line: "")
        }
    }

    /// The draft to type into the opened session, or nil. With -GSWatchSend the draft is sent as a person would with the keyboard, and nothing is typed.
    /// With -GSWatchTap the named option of the open question is answered as its button would. A typed draft or a tap answers the question when there is one, else it is a reply.
    @MainActor static func draft(for row: WatchRow, model: WatchModel) async -> String? {
        guard row.id == args.string(forKey: "GSWatchOpen"), model.keptReply(for: row.id) == nil, !model.sent.contains(row.id) else { return nil }
        let tap = args.string(forKey: "GSWatchTap")
        guard tap != nil || args.string(forKey: "GSWatchDraft") != nil else { return nil }
        await model.refreshSession(row.id)
        var question: WatchPrompt?
        if case .loaded(let session) = model.session { question = session.prompts.first { $0.answerable } }
        if let tap {
            if let question { await model.answer(tap, to: question, in: row) }
            return nil
        }
        guard let text = args.string(forKey: "GSWatchDraft") else { return nil }
        guard args.bool(forKey: "GSWatchSend") else { return text }
        if let question { await model.answer(text, to: question, in: row) } else { await model.reply(text, to: row.id, title: row.title) }
        return nil
    }
}

/// A microphone that records nothing but a few bytes, so the flow has a file to send.
@MainActor
final class FakeRecordingEngine: RecordingEngine {
    private let allowed: Bool

    init(allowed: Bool) { self.allowed = allowed }

    var micAllowed: Bool? { allowed }
    func requestMic() async -> Bool { allowed }
    func start(to url: URL) throws { try Data("fake".utf8).write(to: url) }
    func stop() {}
    func discard() {}
}

/// An iPhone link that takes every file and never answers.
final class FakeRecordingTransport: RecordingTransport {
    let isReachable: Bool

    init(reachable: Bool) { isReachable = reachable }

    func send(file: URL, id: String) -> Bool { true }
    func cancel(id: String) {}
    func outstanding() -> Set<String> { [] }
}

/// Answers as the iPhone would, from fixed sessions. The `phone`, `server` and `signedout` modes fail every ask, to show each unreachable state.
struct FixtureRelay: Relay {
    let mode: String

    private let rows = [
        WatchRow(id: "s1", title: "Fix the flaky upload test", dot: .awaiting, line: "agent-chat"),
        WatchRow(id: "s2", title: "Clean up the build folder", dot: .awaiting, line: "tinacms"),
        WatchRow(id: "s3", title: "Draft the sprint review email", dot: .ready, line: "sprint-review"),
        WatchRow(id: "s4", title: "Bump the examples to React 19", dot: .ready, line: "tinacms"),
    ]

    private let sessions: [String: WatchSession] = [
        "s1": WatchSession(id: "s1", title: "Fix the flaky upload test", state: .waiting,
                           prompts: [WatchPrompt(kind: .question, title: "Storage", text: "Which database should the upload queue use?", options: ["SQLite", "Postgres"], requestID: "q1", answerable: true)],
                           latest: "The test fails because it starts the upload before the server has finished its setup. I can wait for the **ready** event instead."),
        "s2": WatchSession(id: "s2", title: "Clean up the build folder", state: .waiting,
                           prompts: [WatchPrompt(kind: .permission, title: "Bash wants to run a command", text: "rm -rf apple/build")]),
        "s5": WatchSession(id: "s5", title: "Rename the settings screen", state: nil, latest: "I renamed the screen and updated its two links."),
        "s3": WatchSession(id: "s3", title: "Draft the sprint review email", state: .idle,
                           latest: "The draft is in your Drafts folder. It covers the four finished PBIs and the two that carried over. Do you want a shorter version for the team chat?"),
    ]

    func ask(_ request: WatchRequest) async -> WatchResponse {
        switch mode {
        case "phone": return WatchResponse(.problem(.phoneUnreachable))
        case "server": return WatchResponse(.problem(.serverUnreachable))
        case "signedout": return WatchResponse(.problem(.signedOut))
        default: break
        }
        switch request.action {
        case .waiting: return WatchResponse(.waiting(rows))
        case .session(let id): return WatchResponse(.session(sessions[id] ?? WatchSession(id: id, title: "Session", state: .idle)))
        case .reply, .answer: return WatchResponse(.sent)
        }
    }
}
#endif
