import Foundation
import GhostShellKit
import Observation

/// A short line the routine screens show after a write, such as Saved or Started, in the page's words. `open` is the session a Run now started.
struct RoutineNote: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var isProblem = false
    var open: String?
    /// How long it stays. A note with an Open button lasts longer, as on the page (`public/ui/toast.js:19`).
    var life: Duration

    init(text: String, isProblem: Bool = false, open: String? = nil) {
        self.text = text
        self.isProblem = isProblem
        self.open = open
        life = .seconds(open == nil ? 6 : 10)
    }
}

/// The routines and scheduled sessions, kept fresh while the window is visible. Screens read it from `AppModel.routines` and call `wrote()` after a write.
@Observable @MainActor
public final class RoutinesStore {
    public private(set) var routines: [RoutineSummary]?
    public private(set) var scheduled: [ScheduledSummary]?
    public private(set) var features = ServerFeatures()
    /// False until the features call has answered. Every refresh tries it again, and the routine form does not save before it is true.
    public private(set) var featuresLoaded = false
    /// Why the last features call failed, for the form to show while it keeps trying. Nil once it has answered.
    public private(set) var featuresFailure: String?
    /// The server's own line when routines.json or scheduled.json cannot be read.
    public private(set) var problem: String?
    public private(set) var scheduledProblem: String?
    /// Why the first load failed. A later failed poll keeps the list it has.
    public private(set) var failure: String?
    /// Why the last scheduled load failed. The list it has stays on screen, as on the page, and a good load clears this.
    public private(set) var scheduledFailure: String?
    private(set) var note: RoutineNote?
    private(set) var sidebarNote: RoutineNote?
    /// Set by AppModel, so a write also loads the session list at once and a new run shows in the sidebar.
    var afterWrite: (@MainActor () async -> Void)?

    private var client: GhostShellClient?
    private var polling: Task<Void, Never>?
    private var noteTask: Task<Void, Never>?
    private var sidebarNoteTask: Task<Void, Never>?
    private static let interval = Duration.seconds(5)

    public init() {}

    func start(_ client: GhostShellClient, polling visible: Bool) {
        stop()
        self.client = client
        if visible { poll() }
    }

    func stop() {
        polling?.cancel()
        polling = nil
        client = nil
        routines = nil
        scheduled = nil
        features = ServerFeatures()
        featuresLoaded = false
        featuresFailure = nil
        problem = nil
        scheduledProblem = nil
        failure = nil
        scheduledFailure = nil
        dismissNote()
        dismissSidebarNote()
    }

    // MARK: Notes. The store times them, so a change of screen does not start the wait again, as on the page.

    /// Shows `fresh` on the routine screens, replacing any note there.
    func say(_ fresh: RoutineNote) {
        note = fresh
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: fresh.life)
            if !Task.isCancelled, self?.note?.id == fresh.id { self?.note = nil }
        }
    }

    /// Shows `fresh` over the sidebar, which keeps its own note so a move made there does not show again beside it.
    func sayOnSidebar(_ fresh: RoutineNote) {
        sidebarNote = fresh
        sidebarNoteTask?.cancel()
        sidebarNoteTask = Task { [weak self] in
            try? await Task.sleep(for: fresh.life)
            if !Task.isCancelled, self?.sidebarNote?.id == fresh.id { self?.sidebarNote = nil }
        }
    }

    func dismissNote() { noteTask?.cancel(); noteTask = nil; note = nil }
    func dismissSidebarNote() { sidebarNoteTask?.cancel(); sidebarNoteTask = nil; sidebarNote = nil }

    func setVisible(_ shown: Bool) {
        guard client != nil else { return }
        if shown { if polling == nil { poll() } } else { polling?.cancel(); polling = nil }
    }

    private func poll() {
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    /// Loads both lists again. Screens call it after each write, so the result shows at once.
    public func refresh() async {
        guard let client else { return }
        if !featuresLoaded {
            do {
                let loaded = try await client.serverFeatures()
                if self.client === client {
                    features = loaded
                    featuresLoaded = true
                    featuresFailure = nil
                }
            } catch {
                if self.client === client { featuresFailure = error.localizedDescription }
            }
        }
        do {
            let list = try await client.routines()
            guard self.client === client else { return }
            routines = list.routines
            problem = list.problem
            failure = nil
        } catch {
            guard self.client === client else { return }
            if routines == nil { failure = error.localizedDescription }
        }
        guard features.scheduled else {
            // A server that has not answered the features call leaves its reason here, so the screen says why it is empty.
            scheduledFailure = featuresFailure
            return
        }
        do {
            let list = try await client.scheduledSessions()
            guard self.client === client else { return }
            scheduled = list.scheduled
            scheduledProblem = list.problem
            scheduledFailure = nil
        } catch {
            if self.client === client { scheduledFailure = error.localizedDescription }
        }
    }

    /// The server's zone, as the fixed offset on a time it sent. Nil until it has sent one.
    var serverZone: TimeZone? {
        let times = (routines ?? []).compactMap(\.next) + (scheduled ?? []).compactMap(\.at)
        return times.lazy.compactMap(\.offsetMinutes).first.flatMap { TimeZone(secondsFromGMT: $0 * 60) }
    }

    func routine(_ id: String) -> RoutineSummary? { routines?.first { $0.id == id } }

    // MARK: Writes. Each says what happened in `note`, then loads the lists again.

    func run(_ r: RoutineSummary) async {
        await attempt { client in
            let started = try await client.runRoutine(id: r.id)
            return RoutineNote(text: "Started “\(r.title)”.", open: started.sessionId)
        }
    }

    /// The card's switch is silent on the page, so it passes `says: false`. The menu's Pause and Resume leave a note.
    func setEnabled(_ r: RoutineSummary, _ on: Bool, says: Bool = true) async {
        await attempt { client in
            try await client.setRoutineEnabled(id: r.id, on)
            return says ? RoutineNote(text: "\(on ? "Resumed" : "Paused") “\(r.title)”.") : nil
        }
    }

    @discardableResult
    func delete(_ r: RoutineSummary) async -> Bool {
        await attempt { client in
            try await client.deleteRoutine(id: r.id)
            return RoutineNote(text: "Deleted “\(r.title)”.")
        }
    }

    func startNow(_ s: ScheduledSummary) async {
        await attempt { client in
            let started = try await client.startScheduled(id: s.id)
            return RoutineNote(text: "Started “\(s.title)”.", open: started.sessionId)
        }
    }

    func cancel(_ s: ScheduledSummary) async {
        await attempt { client in
            try await client.cancelScheduled(id: s.id)
            return RoutineNote(text: "Cancelled “\(s.title)”.")
        }
    }

    @discardableResult
    func delete(_ s: ScheduledSummary) async -> Bool {
        await attempt { client in
            try await client.deleteScheduled(id: s.id)
            return RoutineNote(text: "Deleted “\(s.title)”.")
        }
    }

    /// Runs one write. A refusal reads as a problem note in the server's own words. Returns whether the server took it.
    @discardableResult
    private func attempt(_ write: (GhostShellClient) async throws -> RoutineNote?) async -> Bool {
        guard let client else { return false }
        var done = true
        do {
            if let made = try await write(client) { say(made) }
        } catch {
            say(RoutineNote(text: error.localizedDescription, isProblem: true))
            done = false
        }
        await wrote()
        return done
    }

    /// Loads the lists and the session list again after a write.
    func wrote() async {
        await refresh()
        await afterWrite?()
    }
}
