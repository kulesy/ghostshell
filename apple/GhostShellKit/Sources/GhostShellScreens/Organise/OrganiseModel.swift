import Foundation
import GhostShellKit
import Observation

/// What the organising menus, drops and name sheets share: the question or error on screen, and every action that edits the layout.
/// Each action sends the page's request, then reads the index again at once so the sidebar does not wait for the next poll.
/// A move or nest of one session shows its guess first and goes back if the server refuses, as the page's does.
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
        /// Sends the name. `away` is true when a click elsewhere saved it, and Return did not.
        var run: @MainActor (_ text: String, _ away: Bool) async -> String?

        /// Where the name is typed. A session's or group's name goes on its own row and a new group's where the page draws its form.
        /// A project's goes in the projects rail on the Mac. The rest use the sheet.
        enum Target: Equatable { case sheet, session(String), group(String), newGroup, newProject, project(String) }

        /// True where the list draws the field itself, so no sheet opens.
        var inline: Bool { target != .sheet }

        /// True where the field is in the projects rail, so closing the rail takes the field away.
        var inRail: Bool {
            switch target {
            case .newProject, .project: true
            default: false
            }
        }
    }

    /// The new parent form the selection turns into, with the title it starts with and the places the picked sessions are in.
    struct Making: Equatable {
        var ids: [String]
        var title: String
        var places: [ParentPlaceOption]
    }

    /// The search list that Move to or Nest under opens on a Mac, for a session row or for the pick bar. Only the view `anchor` names presents it.
    struct Finding: Identifiable, Equatable {
        enum Kind: Equatable { case places, nest }
        enum Subject: Equatable { case one(String), many([String]) }
        enum Anchor: Hashable, Sendable { case line(UUID), bar }
        let id = UUID()
        var kind: Kind
        var subject: Subject
        var anchor: Anchor
    }

    var making: Making?
    var finding: Finding?
    /// What a drag in progress carries: sessions or a group's heading.
    var carrying: [String] = []
    var carryingGroup: String?
    var carryingProject: String?
    /// Keeps a carried drag's hints off the screen: the iPhone sets it until a drop target hears from the drag, and after a quiet spell.
    var dragHidden = false
    /// Whether the drag has reached a drop target, before which an iPhone dims no group: a long press that only opens a menu lifts it too. The Mac's has from its lift.
    var dragMet = false
    var shownCarrying: [String] { dragHidden ? [] : carrying }
    /// What a drop under the pointer would do, which the row, heading, rail row or chip there draws. `overPlace` names the place that set it.
    var over: DragOver?
    var overPlace: String?

    /// Whether a carried group would land beside this group, which an iPhone shows by ringing its heading.
    func takesGroup(beside id: String?) -> Bool {
        guard let id, case let .slot(slot)? = over else { return false }
        return slot.beside == id
    }
    var dragStamp = UUID()
    /// Waits for the mouse button to come up, because a drag source on the Mac is told nothing when its drag ends.
    var dragWatch: Task<Void, Never>?
    #if os(iOS)
    /// The live drag's provider, gone once that drag is over, and the count that tells its end from a later drag's.
    @ObservationIgnored weak var liveDrag: NSItemProvider?
    @ObservationIgnored var dragToken = 0
    /// Where each row and heading of the sidebar list is, which the layer over the list drops on. Unobserved, so a scroll redraws nothing.
    @ObservationIgnored var dropZones: [String: DropZone] = [:]
    @ObservationIgnored let scroller = DragScroller()
    #endif
    /// The ids a request is out for, so a double click archives once and its Undo stays reachable.
    private var working: Set<String> = []
    var asking: Question?
    var naming: Naming?
    var namingProblem: String?
    private(set) var saving = false
    /// What the open inline field holds now, kept so a click that closes the rail can still save it.
    @ObservationIgnored var draft = ""

    private(set) weak var app: AppModel?
    private(set) weak var state: SidebarState?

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

    /// The computers a project's "Runs on" menu lists. Nil until the first answer.
    private(set) var computers: ComputerList?
    @ObservationIgnored private var computersAsked: Date?

    // NOTE: [29 Dec 2026] EK - The page asks as the submenu opens, which a native menu says nothing of. So it is asked as the menu comes within
    // reach, and not again for a few seconds, because each ask starts a CLI on the Mac.
    func loadComputers() {
        guard features.linkedComputers, let client = app?.client, computersAsked.map({ Date().timeIntervalSince($0) > 15 }) ?? true else { return }
        computersAsked = Date()
        Task {
            do { computers = try await client.computers() } catch is CancellationError {} catch {
                computers = ComputerList(failed: [.init(error: error.localizedDescription)])
            }
        }
    }

    func setRunsOn(_ project: SessionProject, computer: String?) {
        run { try await $0.setRunsOn(project: project.id, computer: computer) }
    }

    // MARK: Notes

    /// Says what just happened, or why it did not, in the window's toast. A note with an Undo lasts longer, as on the page, so the person can reach it.
    func say(_ text: String, problem: Bool = false, undo: (@MainActor () -> Void)? = nil, undoLabel: String = "Undo") {
        app?.toasts.say(text, problem: problem, action: undo.map { ToastAction(label: undoLabel, run: $0) })
    }

    private func titled(_ row: SessionRow) -> String { row.title.isEmpty ? "Untitled" : row.title }

    // MARK: Sending

    /// Runs `work`, reads the index again, and returns the server's words when it failed.
    @discardableResult
    private func attempt(_ work: (GhostShellClient) async throws -> Void) async -> String? {
        guard let app, let client = app.client else { return GhostShellError.signedOut.localizedDescription }
        var failure: String?
        do { try await app.writing { try await work(client) } } catch { failure = error.localizedDescription }
        await app.refreshIndex()
        return failure
    }

    /// `endsEditing` leaves a phone's edit mode once a bulk write has gone through, and keeps it on a failure so the choice can be retried.
    /// `said` is the note once the write has gone through.
    private func run(endsEditing: Bool = false, said: String? = nil, _ work: @escaping @MainActor (GhostShellClient) async throws -> Void) {
        Task {
            if let failure = await attempt(work) { say(failure, problem: true) } else {
                if let said { say(said) }
                if endsEditing, state?.isPicking == true { clearSelection() }
            }
        }
    }

    private func ask(_ title: String, _ detail: String, action: String, cancel: (@MainActor () -> Void)? = nil, run: @escaping @MainActor () -> Void) {
        asking = Question(title: title, detail: detail, action: action, run: run, cancel: cancel)
    }

    // MARK: Routines

    /// The page's question before a routine or a scheduled session goes, asked where the person is.
    func askDelete(_ routine: RoutineSummary) {
        ask("Delete routine \u{201C}\(routine.title)\u{201D}?", deleteDetail(routine), action: "Delete routine") { [self] in Task { await app?.routines.delete(routine) } }
    }

    func askDelete(_ entry: ScheduledSummary) {
        ask("Delete scheduled session \u{201C}\(entry.title)\u{201D}?", deleteDetail(entry), action: "Delete scheduled session") { [self] in Task { await app?.routines.delete(entry) } }
    }

    // MARK: Names

    func submitName(_ text: String, away: Bool = false) {
        guard let current = naming, !saving else { return }
        let name = OrganiseRules.clean(text)
        if name.isEmpty || name == OrganiseRules.clean(current.was) { naming = nil; return }
        saving = true
        namingProblem = nil
        Task {
            let failure = await current.run(text, away)
            saving = false
            // The rail can close while the name is on its way, and then the sidebar's note is the only place left for a refusal.
            guard naming?.id == current.id else {
                if let failure { say(failure, problem: true) }
                return
            }
            if let failure { namingProblem = failure } else { naming = nil }
        }
    }

    /// A click that closes the rail, or picks another view in it, saves the project name typed there, as clicking away does on the page.
    /// AppKit leaves the focus in a text field when a button is clicked, so the field never sees these clicks.
    func saveRailName() {
        if naming?.inRail == true { submitName(draft, away: true) }
    }

    func cancelName() { naming = nil; namingProblem = nil }

    private func askName(_ title: String, prompt: String, text: String = "", limit: Int, target: Naming.Target = .sheet, run: @escaping @MainActor (_ text: String, _ away: Bool) async -> String?) {
        namingProblem = nil
        draft = text
        naming = Naming(title: title, prompt: prompt, text: text, was: text, limit: limit, target: target, run: run)
    }

    // MARK: One session

    func rename(_ row: SessionRow) {
        askName("Rename session", prompt: "Title", text: row.title, limit: OrganiseRules.titleMax, target: .session(row.id)) { [self] text, _ in
            await attempt { try await $0.renameSession(row.id, title: OrganiseRules.clean(text)) }
        }
    }

    /// A routine's latest run renames the routine, as the page's row does, so the title the list draws follows it.
    func rename(_ row: SessionRow, routine: RoutineRuns) {
        askName("Rename routine", prompt: "Title", text: routine.title ?? row.title, limit: OrganiseRules.titleMax, target: .session(row.id)) { [self] text, _ in
            var change = RoutineRequest()
            change.title = .value(OrganiseRules.clean(text))
            let failure = await attempt { _ = try await $0.editRoutine(id: routine.name, change) }
            await app?.routines.refresh()
            return failure
        }
    }

    /// Moves a routine and its runs to a project, or Home. A toast says where it went, since the view on show drops it.
    func move(routine id: String, titled title: String, to place: RoutineMove) {
        Task {
            if let failure = await attempt({ try await $0.moveRoutine(id, project: place.project) }) {
                say(failure, problem: true)
            } else {
                say("Moved \u{201C}\(title)\u{201D} to \(place.label).")
            }
        }
    }

    /// Shows where `guess` puts the row at once and sends `work`, as the page's `place` and `nest` do. The server's list then replaces the guess, and a refusal
    /// takes it back and says why under `refused`.
    private func moveNow(_ id: String, refused: String, said: String, guess: (SessionIndex) -> SessionIndex, _ work: @escaping @MainActor (GhostShellClient) async throws -> Void) {
        guard let app, let before = app.index else { return }
        guard OrganiseRules.find(before, id) != nil else { return say("\(refused): that session is no longer in the list.", problem: true) }
        let mark = app.show(guess: guess(before))
        Task {
            if let failure = await attempt(work) {
                await app.refreshIndex(redraw: app.restore(before, ifStill: mark))
                say("\(refused): \(failure)", problem: true)
            } else {
                say(said)
            }
        }
    }

    /// Moves a session into a section: Pinned, a group, or a loose list. A drop that leaves it where it is sends nothing.
    func place(_ row: SessionRow, section: String) {
        endSelection(unless: row.id)
        if OrganiseRules.staysPut(index, row, section: section) { return }
        if section == "pinned" {
            return moveNow(row.id, refused: "Not pinned", said: OrganiseRules.pinnedOneNote(titled(row)), guess: { OrganiseRules.placeRow($0, row.id, section: section) }) { try await $0.pinSession(row.id) }
        }
        let group = index.groups.contains { $0.id == section } ? section : nil
        moveNow(row.id, refused: "Not moved", said: OrganiseRules.movedOneNote(titled(row), to: OrganiseRules.placeName(index, [row], section: section)),
                guess: { OrganiseRules.placeRow($0, row.id, section: section) }) { try await $0.moveSession(row.id, group: group) }
    }

    func nest(_ row: SessionRow, under parent: String?) {
        endSelection(unless: row.id)
        guard let parent else {
            let from = OrganiseRules.find(index, row.parent).map(titled) ?? "its parent"
            return moveNow(row.id, refused: "Not moved out", said: OrganiseRules.unnestedOneNote(titled(row), from: from), guess: { OrganiseRules.unnestRow($0, row.id) }) { try await $0.nestSession(row.id, parent: nil) }
        }
        guard let root = OrganiseRules.root(index, parent) else { return }
        if OrganiseRules.nestsNothing(index, row, under: parent) { return }
        state?.setUnfolded(root.id, true)
        moveNow(row.id, refused: "Not nested", said: OrganiseRules.nestedOneNote(titled(row), under: titled(root)), guess: { OrganiseRules.nestRow($0, row.id, under: parent) }) { try await $0.nestSession(row.id, parent: root.id) }
    }

    /// Pins a session to an account, or with nil clears the pin. The server refuses an account that is signed out.
    func pinAccount(_ row: SessionRow, to account: String?) { endSelection(unless: row.id); run { try await $0.pinAccount(id: row.id, account: account) } }

    /// The page's pin menu on a group or project: a choice, or the account a pin spills to when it is out of usage.
    func pinAccount(_ kind: PinKind, id: String, to account: String?, overflow: String?? = nil) { run { try await $0.pinAccount(kind, id: id, account: account, overflow: overflow) } }

    func stop(_ row: SessionRow) { endSelection(unless: row.id); run { try await $0.stopSession(row.id) } }

    /// A session with a chat running below it is asked about first, since archiving stops it. `asksFirst` asks about one running itself too, as a swipe does.
    /// `running` is the open chat's own state, which can be fresher than the row's.
    func archive(_ row: SessionRow, asksFirst: Bool = false, running: Bool? = nil) {
        endSelection(unless: row.id)
        let subs = OrganiseRules.subsRunning(OrganiseRules.every(index), row.id), itself = running ?? OrganiseRules.isRunning(row)
        let asks = asksFirst ? itself || subs > 0 : subs > 0
        if asks { confirmStop(row, subs: subs, itself: itself) } else { archiveOne(row, stop: itself) }
    }

    private func confirmStop(_ row: SessionRow, subs: Int, itself: Bool) {
        ask("Stop and archive \u{201C}\(row.title)\u{201D}?", OrganiseRules.stopQuestion(subs: subs, itself: itself), action: "Stop and archive") { [self] in archiveOne(row, stop: true) }
    }

    /// Without `stop` the server refuses with a 409, which turns into the question.
    private func archiveOne(_ row: SessionRow, stop: Bool) {
        guard working.insert(row.id).inserted else { return }
        Task {
            defer { working.remove(row.id) }
            do {
                try await archiveAndLand(row, stop: stop)
                return
            } catch GhostShellError.running(let itself, let subs, _) {
                confirmStop(row, subs: subs, itself: itself)
            } catch {
                say("Not archived: \(error.localizedDescription)", problem: true)
            }
        }
    }

    /// Archives `row`, says so with an Undo, and, when it was the open chat, opens the next session.
    /// The family leaves the list at once and comes back when the server refuses, as the page's `archive` does, which includes the 409 that asks about a running chat.
    @discardableResult
    private func archiveAndLand(_ row: SessionRow, stop: Bool) async throws -> ArchiveReply {
        guard let app, let client = app.client, let before = app.index else { throw GhostShellError.signedOut }
        let lands = landing(after: [row])
        let mark = app.show(guess: OrganiseRules.withoutFamily(before, row.id))
        let reply: ArchiveReply
        do { reply = try await app.writing { try await client.archiveSession(row.id, stop: stop) } } catch {
            await app.refreshIndex(redraw: app.restore(before, ifStill: mark))
            throw error
        }
        land(lands, in: await app.refreshIndex())
        say("\(reply.stopped ? "Stopped and archived" : "Archived") \u{201C}\(titled(row))\u{201D}\(OrganiseRules.withSubs(reply.subs)).", undo: { [self] in unarchive([row.id], name: titled(row)) })
        return reply
    }

    /// The rows the list draws now, section by section: a folded family, a closed routine and a collapsed section hide theirs.
    func drawn() -> [OpenSection] {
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
    private func land(_ landing: (open: String, next: String?)?, in latest: SessionIndex?) {
        let list = latest ?? index
        guard let landing, let navigator = app?.navigator, navigator.selectedSessionID == landing.open, OrganiseRules.find(list, landing.open) == nil else { return }
        if let next = landing.next, OrganiseRules.find(list, next) != nil { navigator.openSession(next) } else { navigator.clear() }
    }

    /// Takes an archive back, one session at a time as the page does. A session that did not come back keeps `retry` on its note to try again.
    func unarchive(_ ids: [String], name: String? = nil, retry: String = "Undo") {
        let fresh = ids.filter { working.insert($0).inserted }
        guard !fresh.isEmpty else { return }
        Task {
            defer { fresh.forEach { working.remove($0) } }
            guard let app, let client = app.client else { return }
            var restored: [String] = [], failed: [String] = []
            var subs = 0
            var reason = ""
            await app.writing {
                for id in fresh {
                    do { subs += try await client.archiveSession(id, archived: false).subs; restored.append(id) } catch {
                        failed.append(id)
                        if reason.isEmpty { reason = error.localizedDescription }
                    }
                }
            }
            await app.refreshIndex()
            if failed.isEmpty {
                say(fresh.count == 1 && name != nil ? "Unarchived \u{201C}\(name!)\u{201D}\(OrganiseRules.withSubs(subs))." : OrganiseRules.unarchiveNote(restored: restored.count, total: fresh.count, subs: subs))
            } else {
                say(fresh.count == 1 ? "Not unarchived: \(reason)" : OrganiseRules.unarchiveNote(restored: restored.count, total: fresh.count, subs: subs, reason: reason), problem: true, undo: { [self] in unarchive(failed, name: name, retry: retry) }, undoLabel: retry)
            }
        }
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
        guard let state, state.selection.count > 1, !state.selection.contains(id) else { return }
        #if os(macOS)
        state.setSelection(app?.navigator.selectedSessionID.map { [$0] } ?? [], picking: false)
        #else
        state.selection = []
        #endif
    }

    /// The places a finding's Move to lists, read from the index each time so the list follows the sidebar.
    func places(_ finding: Finding) -> [PlaceEntry] {
        switch finding.subject {
        case .one(let id): OrganiseRules.find(index, id).map { OrganiseRules.sessionTargets(index, $0) } ?? []
        case .many(let ids): OrganiseRules.manyTargets(index, OrganiseRules.carried(index, ids))
        }
    }

    /// The sessions a finding's Nest under lists.
    func parents(_ finding: Finding) -> [SessionRow] {
        switch finding.subject {
        case .one(let id): OrganiseRules.find(index, id).map { OrganiseRules.nestTargets(index, $0) } ?? []
        case .many(let ids): OrganiseRules.manyNestTargets(index, ids)
        }
    }

    /// Closes the finding, then moves or nests to `pick`: a section id for Move to, a session id for Nest under.
    func choose(_ finding: Finding, _ pick: String) {
        self.finding = nil
        switch (finding.kind, finding.subject) {
        case (.places, .one(let id)): if let row = OrganiseRules.find(index, id) { place(row, section: pick) }
        case (.places, .many(let ids)): moveMany(ids, section: pick)
        case (.nest, .one(let id)): if let row = OrganiseRules.find(index, id) { nest(row, under: pick) }
        case (.nest, .many(let ids)): nestMany(ids, under: pick)
        }
    }

    func clearSelection() {
        #if os(macOS)
        // The open chat stays the list's selection, as it is when nothing is picked.
        state?.setSelection(app?.navigator.selectedSessionID.map { [$0] } ?? [], picking: false)
        #else
        state?.selection = []
        #endif
        state?.editing = false
    }

    func moveMany(_ ids: [String], section: String) {
        let to = OrganiseRules.target(index, section: section)
        if OrganiseRules.changesNothing(index, ids, to) { return }
        let place = OrganiseRules.placeName(index, OrganiseRules.carried(index, ids), section: section)
        placeMany(ids, to) { section == "pinned" ? OrganiseRules.pinnedNote($0) : OrganiseRules.movedNote($0, to: place) }
    }

    func nestMany(_ ids: [String], under parent: String?) {
        guard let parent else { return placeMany(ids, .parent(nil), OrganiseRules.unnestedNote) }
        guard let root = OrganiseRules.root(index, parent) else { say("Not nested: that session is no longer in the list.", problem: true); return }
        if let refusal = OrganiseRules.refuseNest(index, ids, under: parent) { say(refusal, problem: true); return }
        if OrganiseRules.changesNothing(index, ids, .parent(root.id)) { return }
        state?.setUnfolded(root.id, true)
        let name = titled(root)
        placeMany(ids, .parent(root.id)) { OrganiseRules.nestedNote($0, under: name) }
    }

    /// One write for several sessions, with one Undo on the note.
    /// The picked rows show in their new place at once and come back on a refusal, as the page's `placeMany` does.
    private func placeMany(_ ids: [String], _ to: ManyTarget, _ note: @escaping (Int) -> String) {
        guard let app, let before = app.index else { return }
        var parent: String?
        let refused: String
        switch to {
        case .parent(let id?):
            parent = id
            refused = "Not nested"
        case .parent(nil): refused = "Not moved out"
        case .pinned: refused = "Not pinned"
        case .group: refused = "Not moved"
        }
        guard ids.allSatisfy({ OrganiseRules.find(before, $0) != nil }), parent.map({ OrganiseRules.find(before, $0) != nil }) ?? true else {
            return say("\(refused): a session is no longer in the list.", problem: true)
        }
        let guess = OrganiseRules.guessMany(before, ids, to: to)
        if guess == before { return }
        let mark = app.show(guess: guess)
        Task {
            var reply: ManyReply?
            if let failure = await attempt({ reply = try await $0.placeSessions(ids, to: to) }) {
                await app.refreshIndex(redraw: app.restore(before, ifStill: mark))
                return say("\(refused): \(failure)", problem: true)
            }
            if state?.isPicking == true { clearSelection() }
            guard let reply, reply.count > 0 else { return }
            var undo: (@MainActor () -> Void)?
            if let token = reply.undo { undo = { [self] in undoPlace(token, count: reply.count) } }
            say(note(reply.count), undo: undo)
        }
    }

    /// The server spends the token before it restores, so a failed Undo has nothing to retry and shows no button.
    private func undoPlace(_ token: String, count: Int) {
        Task {
            var failure: String?
            do { _ = try await app?.client?.undoPlace(token) } catch { failure = error.localizedDescription }
            await app?.refreshIndex()
            if let failure { say("Not undone: \(failure)", problem: true) } else { say(OrganiseRules.manyUndoNote(count)) }
        }
    }

    // MARK: New parent

    /// Opens the form that names a new parent for the picked sessions, where the selection bar was.
    func startParent(_ ids: [String]) {
        let rows = ids.compactMap { OrganiseRules.find(index, $0) }
        guard rows.count > 1 else { return }
        making = Making(ids: rows.map(\.id), title: OrganiseRules.parentTitle(rows.map(titled)), places: OrganiseRules.parentPlaces(index, rows.map(\.id)))
    }

    func cancelParent() { making = nil }

    /// A new parent takes two sessions or more, and only a server that has them.
    func makesParent(_ ids: [String]) -> Bool { ids.count > 1 && features.newParent }

    /// Makes the parent. A refusal says why and keeps the form and the selection, so the choice can be tried again.
    func makeParent(title: String, place: ParentPlace?) async -> Bool {
        guard let making else { return false }
        var made: MadeParent?
        let name = OrganiseRules.clean(title)
        if let failure = await attempt({ made = try await $0.newParent(ids: making.ids, title: name, place: place) }) {
            say(failure, problem: true)
            return false
        }
        guard let made else { return false }
        self.making = nil
        clearSelection()
        state?.setUnfolded(made.id, true)
        say(OrganiseRules.parentNote(made.title, count: making.ids.count), undo: { [self] in undoParent(made) })
        return true
    }

    /// A failed Undo keeps its button only when the server could not do it, and not when it refused, as after the ten minutes.
    private func undoParent(_ made: MadeParent) {
        Task {
            var back: TakenBackParent?
            var failure: Error?
            do { back = try await app?.client?.undoParent(made.id) } catch { failure = error }
            await app?.refreshIndex()
            if let failure {
                var refused = false
                if case .refused(let status, _, _, _)? = failure as? GhostShellError { refused = status < 500 }
                var retry: (@MainActor () -> Void)?
                if !refused { retry = { [self] in undoParent(made) } }
                say("Not undone: \(failure.localizedDescription)", problem: true, undo: retry)
            } else if let back {
                say(OrganiseRules.parentUndoNote(made.title, removed: back.removed, stopped: back.stopped))
            }
        }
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
        var done: [String] = [], stopped = 0, subs = 0
        var refused: [String] = []
    }

    /// Archives one session at a time, as the page does. A chat found running when none were meant to be stopped is asked about once more.
    private func archiveBatch(_ rows: [SessionRow], stop: Bool, tally: Tally) {
        Task {
            guard let app, let client = app.client, let before = app.index else { return }
            var tally = tally
            var busy: [SessionRow] = []
            var itself = 0, below = 0
            let lands = landing(after: rows)
            var archived: [SessionRow] = []
            // Every family leaves at once, and only the refused ones come back, as the page's `archiveAll` does.
            let without: ([SessionRow]) -> SessionIndex = { gone in gone.reduce(before) { OrganiseRules.withoutFamily($0, $1.id) } }
            let mark = app.show(guess: without(rows))
            await app.writing {
                for row in rows {
                    do {
                        let reply = try await client.archiveSession(row.id, stop: stop)
                        archived.append(row)
                        tally.done.append(row.id)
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
            }
            let restored = archived.count < rows.count && app.restore(without(archived), ifStill: mark)
            let latest = await app.refreshIndex(redraw: restored)
            if !archived.isEmpty { land(lands, in: latest) }
            let settled = tally.total - busy.count
            // The note carries one Undo for the sessions that went. A failure comes first when some were refused.
            let note = settled > 0 ? OrganiseRules.archiveNote(archived: tally.done.count, total: settled, stopped: tally.stopped, subs: tally.subs, reason: tally.refused.first ?? "") : nil
            let partial = tally.done.count < settled
            let sayNote: @MainActor () -> Void = { [self] in
                guard let note else { return }
                let gone = tally.done
                var undo: (@MainActor () -> Void)?
                if !gone.isEmpty { undo = { [self] in unarchive(gone) } }
                say(note, problem: partial, undo: undo)
            }
            guard !busy.isEmpty else { sayNote(); return }
            // The question comes first. The note follows once it is answered.
            let carried = tally
            ask("Stop and archive \(OrganiseRules.sessions(busy.count))?", OrganiseRules.batchStopDetail(running: itself, subs: below), action: "Stop and archive", cancel: sayNote) { [self] in
                archiveBatch(busy, stop: true, tally: carried)
            }
        }
    }

    // MARK: Groups

    func newGroup() {
        let project = view
        let name = project.flatMap { id in index.projects.first { $0.id == id }?.name }
        askName(name.map { "New group in \($0)" } ?? "New group", prompt: "New group", limit: OrganiseRules.nameMax, target: .newGroup) { [self] text, _ in
            await attempt { _ = try await $0.addGroup(name: text, project: project) }
        }
    }

    /// The page's "New group here": the project comes on show, and the field opens after its groups.
    func newGroup(in project: SessionProject) {
        state?.project = project.id
        newGroup()
    }

    func rename(_ group: SessionGroup) {
        askName("Rename group", prompt: "Name", text: group.name, limit: OrganiseRules.nameMax, target: .group(group.id)) { [self] text, _ in
            await attempt { try await $0.renameGroup(group.id, name: text) }
        }
    }

    func move(_ group: SessionGroup, toProject project: String?) {
        let to = index.projects.first { $0.id == project }?.name ?? "Home"
        run(said: OrganiseRules.movedGroupNote(group.name, to: to)) { try await $0.moveGroup(group.id, project: project) }
    }

    /// A step up or down from the menu, noted as the page does.
    func order(_ group: SessionGroup, _ side: OrderSide, beside: String) {
        run(said: OrganiseRules.orderedNote(group.name, up: side == .before)) { try await $0.orderGroup(group.id, side, beside: beside) }
    }

    /// A drop on another group's heading, which says where the group went.
    func order(_ group: SessionGroup, dropOn other: SessionGroup, _ side: OrderSide) {
        run(said: OrganiseRules.orderedBesideNote(group.name, beside: other.name, side: side)) { try await $0.orderGroup(group.id, side, beside: other.id) }
    }

    /// A drop on another project's row in the rail, which says where the project went.
    func order(_ project: SessionProject, dropOn other: SessionProject, _ side: OrderSide) {
        run(said: OrganiseRules.orderedBesideNote(project.name, beside: other.name, side: side)) { try await $0.orderProject(project.id, side, beside: other.id) }
    }

    func order(_ project: SessionProject, _ side: OrderSide, beside: String) {
        run(said: OrganiseRules.orderedNote(project.name, up: side == .before)) { try await $0.orderProject(project.id, side, beside: beside) }
    }

    func delete(_ group: SessionGroup) {
        ask(OrganiseRules.deleteGroupQuestion(group), OrganiseRules.deleteDetail(group), action: "Delete group") { [self] in
            Task {
                var removed: RemovedGroup?
                let failure = await attempt { removed = try await $0.removeGroup(group.id) }
                if let failure { return say(failure, problem: true) }
                say("Deleted \u{201C}\(group.name)\u{201D}\(removed?.stopped == true ? " and stopped its chat" : "").")
                if let navigator = app?.navigator, OrganiseRules.isOnScreen(group, page: navigator.page, selected: navigator.selectedSessionID) { navigator.clear() }
            }
        }
    }

    // MARK: Projects

    /// The Mac types a project's name in the projects rail, which opens for it. The phone keeps its name sheet.
    private func projectName(_ target: Naming.Target) -> Naming.Target {
        #if os(macOS)
        app?.rail.reveal()
        return target
        #else
        return .sheet
        #endif
    }

    func newProject() {
        askName("New project", prompt: "Name", limit: OrganiseRules.nameMax, target: projectName(.newProject)) { [self] text, away in
            var made: MadeFolder?
            let failure = await attempt { made = try await $0.addProject(name: text) }
            // A name saved by clicking away leaves the view where that click took it.
            if failure == nil, !away, let made { state?.project = made.id }
            return failure
        }
    }

    func rename(_ project: SessionProject) {
        askName("Rename project", prompt: "Name", text: project.name, limit: OrganiseRules.nameMax, target: projectName(.project(project.id))) { [self] text, _ in
            await attempt { try await $0.renameProject(project.id, name: text) }
        }
    }

    func delete(_ project: SessionProject) {
        ask("Delete project \u{201C}\(project.name)\u{201D}?", OrganiseRules.deleteDetail(project, in: index), action: "Delete project") { [self] in
            run { try await $0.removeProject(project.id) }
        }
    }
}
