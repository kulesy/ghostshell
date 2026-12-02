import Foundation
import GhostShellKit
import Observation

/// What the organising menus, drops and name sheets share: the question or error on screen, and every action that edits the layout.
/// Each action sends the page's request, then reads the index again at once so the sidebar does not wait for the next poll.
@Observable @MainActor
final class OrganiseModel {
    /// A confirmation, such as deleting a group. `run` does the work once the person agrees.
    struct Question: Identifiable {
        let id = UUID()
        var title: String
        var detail: String
        var action: String
        var run: @MainActor () -> Void
        var cancel: (@MainActor () -> Void)?
    }

    /// A name to type, for a new or renamed session, group or project. `run` returns the server's words when it refuses.
    struct Naming: Identifiable {
        let id = UUID()
        var title: String
        var prompt: String
        var text: String
        var was: String
        var limit: Int
        var target: Target = .sheet
        var run: @MainActor (String) async -> String?

        /// Where the name is typed. A session's or group's name goes on its own row and a new group's at the top of the list, as on the page. The rest use the sheet.
        enum Target: Equatable { case sheet, session(String), group(String), newGroup }

        /// True where the list draws the field itself, so no sheet opens.
        var inline: Bool { target != .sheet }
    }

    var problem: String?
    var asking: Question?
    var naming: Naming?
    var namingProblem: String?
    private(set) var saving = false

    private weak var app: AppModel?
    private weak var state: SidebarState?

    func bind(_ app: AppModel, _ state: SidebarState) {
        (self.app, self.state) = (app, state)
        app.organise = self
    }

    var index: SessionIndex { app?.index ?? SessionIndex() }
    var features: SessionFeatures { index.features ?? SessionFeatures() }
    var view: String? { SidebarOutline.view(state?.project, in: index) }
    /// The accounts the Account menu lists, which the app holds for the composer too.
    var accounts: [Account]? { app?.accounts }

    func loadAccounts() async { await app?.loadAccounts() }

    // MARK: Sending

    /// Runs `work`, reads the index again, and returns the server's words when it failed.
    @discardableResult
    private func attempt(_ work: (GhostShellClient) async throws -> Void) async -> String? {
        guard let client = app?.client else { return GhostShellError.signedOut.localizedDescription }
        var failure: String?
        do { try await work(client) } catch { failure = error.localizedDescription }
        await app?.refreshIndex()
        return failure
    }

    /// `endsEditing` leaves a phone's edit mode once a bulk write has gone through, and keeps it on a failure so the choice can be retried.
    private func run(endsEditing: Bool = false, _ work: @escaping @MainActor (GhostShellClient) async throws -> Void) {
        Task {
            if let failure = await attempt(work) { problem = failure } else if endsEditing, state?.editing == true { clearSelection() }
        }
    }

    private func ask(_ title: String, _ detail: String, action: String, cancel: (@MainActor () -> Void)? = nil, run: @escaping @MainActor () -> Void) {
        asking = Question(title: title, detail: detail, action: action, run: run, cancel: cancel)
    }

    // MARK: Names

    func submitName(_ text: String) {
        guard let current = naming, !saving else { return }
        let name = OrganiseRules.clean(text)
        if name.isEmpty || name == OrganiseRules.clean(current.was) { naming = nil; return }
        saving = true
        namingProblem = nil
        Task {
            let failure = await current.run(text)
            saving = false
            if let failure { namingProblem = failure } else { naming = nil }
        }
    }

    func cancelName() { naming = nil; namingProblem = nil }

    private func askName(_ title: String, prompt: String, text: String = "", limit: Int, target: Naming.Target = .sheet, run: @escaping @MainActor (String) async -> String?) {
        namingProblem = nil
        naming = Naming(title: title, prompt: prompt, text: text, was: text, limit: limit, target: target, run: run)
    }

    // MARK: One session

    func rename(_ row: SessionRow) {
        askName("Rename session", prompt: "Title", text: row.title, limit: OrganiseRules.titleMax, target: .session(row.id)) { [self] text in
            await attempt { try await $0.renameSession(row.id, title: OrganiseRules.clean(text)) }
        }
    }

    /// A routine's latest run renames the routine, as the page's row does, so the title the list draws follows it.
    func rename(_ row: SessionRow, routine: RoutineRuns) {
        askName("Rename routine", prompt: "Title", text: routine.title ?? row.title, limit: OrganiseRules.titleMax, target: .session(row.id)) { [self] text in
            var change = RoutineRequest()
            change.title = .value(OrganiseRules.clean(text))
            let failure = await attempt { _ = try await $0.editRoutine(id: routine.name, change) }
            await app?.routines.refresh()
            return failure
        }
    }

    /// Moves a routine and its runs to a project, or Home. The sidebar says where it went, since the view on show drops it.
    func move(routine id: String, titled title: String, to place: RoutineMove) {
        Task {
            if let failure = await attempt({ try await $0.moveRoutine(id, project: place.project) }) {
                problem = failure
            } else {
                app?.routines.sidebarNote = RoutineNote(text: "Moved \u{201C}\(title)\u{201D} to \(place.label).")
            }
        }
    }

    func pin(_ row: SessionRow) { endSelection(unless: row.id); run { try await $0.pinSession(row.id) } }

    /// Moves a session into a section: Pinned, a group, or a loose list. A drop that leaves it where it is sends nothing.
    func place(_ row: SessionRow, section: String) {
        endSelection(unless: row.id)
        if OrganiseRules.staysPut(index, row, section: section) { return }
        if section == "pinned" { return run { try await $0.pinSession(row.id) } }
        let group = index.groups.contains { $0.id == section } ? section : nil
        run { try await $0.moveSession(row.id, group: group) }
    }

    func nest(_ row: SessionRow, under parent: String?) {
        endSelection(unless: row.id)
        guard let parent else { return run { try await $0.nestSession(row.id, parent: nil) } }
        guard let root = OrganiseRules.root(index, parent) else { return }
        if OrganiseRules.nestsNothing(index, row, under: parent) { return }
        state?.setUnfolded(root.id, true)
        run { try await $0.nestSession(row.id, parent: root.id) }
    }

    /// Pins a session to an account, or with nil clears the pin. The server refuses an account that is signed out.
    func pinAccount(_ row: SessionRow, to account: String?) { endSelection(unless: row.id); run { try await $0.pinAccount(id: row.id, account: account) } }

    func stop(_ row: SessionRow) { endSelection(unless: row.id); run { try await $0.stopSession(row.id) } }

    /// A session with a chat running below it is asked about first, since archiving stops it. `asksFirst` asks about one running itself too, as a swipe does.
    func archive(_ row: SessionRow, asksFirst: Bool = false) {
        endSelection(unless: row.id)
        let all = OrganiseRules.every(index)
        let subs = OrganiseRules.subsRunning(all, row.id), itself = OrganiseRules.isRunning(row)
        let asks = asksFirst ? OrganiseRules.stopsFirst(all, row) : subs > 0
        if asks { confirmStop(row, subs: subs, itself: itself) } else { archiveOne(row, stop: itself) }
    }

    private func confirmStop(_ row: SessionRow, subs: Int, itself: Bool) {
        ask("Stop and archive \u{201C}\(row.title)\u{201D}?", OrganiseRules.stopQuestion(subs: subs, itself: itself), action: "Stop and archive") { [self] in archiveOne(row, stop: true) }
    }

    /// Without `stop` the server refuses with a 409 when a chat is running, which turns into the question.
    private func archiveOne(_ row: SessionRow, stop: Bool) {
        Task {
            do {
                try await archiveAndLand(row, stop: stop)
                return
            } catch GhostShellError.running(let itself, let subs, _) {
                confirmStop(row, subs: subs, itself: itself)
            } catch {
                problem = error.localizedDescription
            }
            await app?.refreshIndex()
        }
    }

    /// Archives `row` and, when it was the open chat, opens the next session. The chat header calls this and asks about a running chat itself.
    func archiveAndLand(_ row: SessionRow, stop: Bool) async throws {
        guard let client = app?.client else { throw GhostShellError.signedOut }
        let lands = landing(after: [row])
        try await client.archiveSession(row.id, stop: stop)
        await app?.refreshIndex()
        land(lands)
    }

    /// The rows the list draws now, section by section: a folded family, a closed routine and a collapsed section hide theirs.
    private func drawn() -> [OpenSection] {
        SidebarOutline.sections(index, view: state?.project, idleRoutines: state?.idleRoutines ?? []).map { section in
            guard state?.isOpen(section.id) != false else { return OpenSection(id: section.id, rows: []) }
            // A closure and not a local function, because a local function inside this closure is not on the main actor.
            let family: (SessionRow) -> [String] = { row in [row.id] + (self.state?.isUnfolded(row.id) != false ? row.children.map(\.id) : []) }
            if section.kind == .routines {
                let open = section.buckets.filter { $0.heading == nil || state?.isOpen($0.id) != false }
                return OpenSection(id: section.id, rows: open.flatMap(\.routines).flatMap { [$0.latest.id] + (state?.openEarlier.contains($0.id) == true ? $0.earlier.map(\.id) : []) })
            }
            return OpenSection(id: section.id, rows: section.rows.flatMap(family))
        }
    }

    /// Where the open chat goes when `rows` and what is nested under them are archived, read before the archive while the list still draws them.
    /// Nil when the open chat is not among them. `next` nil means Home.
    private func landing(after rows: [SessionRow]) -> (open: String, next: String?)? {
        guard let open = app?.navigator.selectedSessionID else { return nil }
        let all = OrganiseRules.every(index)
        let gone = rows.flatMap { [$0.id] + OrganiseRules.descendants(all, of: $0.id).map(\.id) }
        guard gone.contains(open) else { return nil }
        return (open, OrganiseRules.nextOpen(index, sections: drawn(), gone: gone))
    }

    /// Opens the session the archive chose in place of the open chat, as the page's archive does, or goes Home. A chat the person has since left stays left,
    /// and so does one the archive did not take.
    private func land(_ landing: (open: String, next: String?)?) {
        guard let landing, let navigator = app?.navigator, navigator.selectedSessionID == landing.open, OrganiseRules.find(index, landing.open) == nil else { return }
        if let next = landing.next, OrganiseRules.find(index, next) != nil { navigator.openSession(next) } else { navigator.clear() }
    }

    // MARK: Several sessions

    /// The chosen rows in the order the sidebar draws them, for a write that sends them together.
    func ordered(_ chosen: Set<String>) -> [String] {
        var drawn: [String] = []
        for section in SidebarOutline.sections(index, view: state?.project) {
            if section.kind == .routines {
                drawn += section.buckets.flatMap(\.routines).flatMap { [$0.latest] + $0.earlier }.map(\.id)
            } else {
                drawn += section.rows.flatMap { [$0] + $0.children }.map(\.id)
            }
        }
        let rest = OrganiseRules.every(index).map(\.id).filter { chosen.contains($0) && !drawn.contains($0) }
        return (drawn + rest).filter(chosen.contains)
    }

    /// The whole selection when `row` is one of several chosen rows, in drawn order. Nil when the row stands alone.
    func selection(with row: SessionRow) -> [String]? {
        guard let chosen = state?.selection, chosen.count > 1, chosen.contains(row.id) else { return nil }
        return ordered(chosen)
    }

    /// A menu or drop on a row outside the selection ends it, as in Finder.
    private func endSelection(unless id: String) {
        if let state, state.selection.count > 1, !state.selection.contains(id) { state.selection = [] }
    }

    func clearSelection() {
        state?.selection = []
        state?.editing = false
    }

    func moveMany(_ ids: [String], section: String) {
        let to = OrganiseRules.target(index, section: section)
        if OrganiseRules.changesNothing(index, ids, to) { return }
        run(endsEditing: true) { try await $0.placeSessions(ids, to: to) }
    }

    func nestMany(_ ids: [String], under parent: String?) {
        guard let parent else { return run(endsEditing: true) { try await $0.placeSessions(ids, to: .parent(nil)) } }
        guard let root = OrganiseRules.root(index, parent) else { problem = "Not nested: that session is no longer in the list."; return }
        if let refusal = OrganiseRules.refuseNest(index, ids, under: parent) { problem = refusal; return }
        if OrganiseRules.changesNothing(index, ids, .parent(root.id)) { return }
        state?.setUnfolded(root.id, true)
        run(endsEditing: true) { try await $0.placeSessions(ids, to: .parent(root.id)) }
    }

    /// Archives the topmost chosen sessions, which take the ones below them along. Several with a chat running are asked about once.
    func archiveMany(_ ids: [String]) {
        let rows = OrganiseRules.topmost(index, ids)
        clearSelection()
        if rows.count < 2 {
            // A lone Archive button reads plain, so a running chat is asked about first, as the page's archiveOrAsk does.
            if let row = rows.first { archive(row, asksFirst: true) }
            return
        }
        let all = OrganiseRules.every(index)
        let running = rows.filter(OrganiseRules.isRunning).count
        let below = rows.reduce(0) { $0 + OrganiseRules.subsRunning(all, $1.id) }
        if running == 0 && below == 0 { return archiveBatch(rows, stop: false, tally: Tally(total: rows.count)) }
        ask("Stop and archive \(OrganiseRules.sessions(rows.count))?", OrganiseRules.batchStopDetail(running: running, subs: below), action: "Stop and archive") { [self] in
            archiveBatch(rows, stop: true, tally: Tally(total: rows.count))
        }
    }

    private struct Tally {
        var total: Int
        var done = 0, stopped = 0, subs = 0
        var refused: [String] = []
    }

    /// Archives one session at a time, as the page does. A chat found running when none were meant to be stopped is asked about once more.
    private func archiveBatch(_ rows: [SessionRow], stop: Bool, tally: Tally) {
        Task {
            guard let client = app?.client else { return }
            var tally = tally
            var busy: [SessionRow] = []
            var itself = 0, below = 0
            let lands = landing(after: rows)
            var archived: [SessionRow] = []
            for row in rows {
                do {
                    let reply = try await client.archiveSession(row.id, stop: stop)
                    archived.append(row)
                    tally.done += 1
                    tally.stopped += reply.stoppedCount
                    tally.subs += reply.subs
                } catch GhostShellError.running(let isRunning, let subs, _) {
                    busy.append(row)
                    itself += isRunning ? 1 : 0
                    below += subs
                } catch {
                    tally.refused.append(error.localizedDescription)
                }
            }
            await app?.refreshIndex()
            if !archived.isEmpty { land(lands) }
            let settled = tally.total - busy.count
            let note = tally.done < settled
                ? OrganiseRules.archiveNote(archived: tally.done, total: settled, stopped: tally.stopped, subs: tally.subs, reason: tally.refused.first ?? "") : nil
            guard !busy.isEmpty else { if let note { problem = note }; return }
            // The question comes first. The note follows once it is answered.
            let carried = tally
            ask("Stop and archive \(OrganiseRules.sessions(busy.count))?", OrganiseRules.batchStopDetail(running: itself, subs: below), action: "Stop and archive", cancel: { [self] in if let note { problem = note } }) { [self] in
                archiveBatch(busy, stop: true, tally: carried)
            }
        }
    }

    // MARK: Groups

    func newGroup() {
        let project = view
        let name = project.flatMap { id in index.projects.first { $0.id == id }?.name }
        askName(name.map { "New group in \($0)" } ?? "New group", prompt: "Name", limit: OrganiseRules.nameMax, target: .newGroup) { [self] text in
            await attempt { _ = try await $0.addGroup(name: text, project: project) }
        }
    }

    func rename(_ group: SessionGroup) {
        askName("Rename group", prompt: "Name", text: group.name, limit: OrganiseRules.nameMax, target: .group(group.id)) { [self] text in
            await attempt { try await $0.renameGroup(group.id, name: text) }
        }
    }

    func move(_ group: SessionGroup, toProject project: String?) { run { try await $0.moveGroup(group.id, project: project) } }

    func order(_ group: SessionGroup, _ side: OrderSide, beside: String) { run { try await $0.orderGroup(group.id, side, beside: beside) } }

    func delete(_ group: SessionGroup) {
        ask("Delete \u{201C}\(group.name)\u{201D}?", OrganiseRules.deleteDetail(group), action: "Delete group") { [self] in
            Task {
                let failure = await attempt { _ = try await $0.removeGroup(group.id) }
                if let failure { return problem = failure }
                if let chat = group.session?.id, app?.navigator.selectedSessionID == chat { app?.navigator.clear() }
            }
        }
    }

    // MARK: Projects

    func newProject() {
        askName("New project", prompt: "Name", limit: OrganiseRules.nameMax) { [self] text in
            var made: MadeFolder?
            let failure = await attempt { made = try await $0.addProject(name: text) }
            if failure == nil, let made { state?.project = made.id }
            return failure
        }
    }

    func rename(_ project: SessionProject) {
        askName("Rename project", prompt: "Name", text: project.name, limit: OrganiseRules.nameMax) { [self] text in
            await attempt { try await $0.renameProject(project.id, name: text) }
        }
    }

    func delete(_ project: SessionProject) {
        ask("Delete \u{201C}\(project.name)\u{201D}?", OrganiseRules.deleteDetail(project, in: index), action: "Delete project") { [self] in
            run { try await $0.removeProject(project.id) }
        }
    }
}
