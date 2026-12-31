import GhostShellKit
import SwiftUI

/// The routine form, for a new routine (`id` nil) or an edit. The body it sends comes from `RoutineDraft.request(against:)`, which sends only what
/// changed, so an edit never re-sends the schedule and re-arms the routine.
struct RoutineFormScreen: View {
    @Environment(AppModel.self) private var model
    let id: String?

    private enum Load { case loading, ready(RoutineBaseline?), missing, failed(String) }
    @State private var load = Load.loading
    @State private var draft: RoutineDraft?
    @State private var loaded = RoutinePrompt()

    var body: some View {
        Group {
            switch load {
            case .loading: LoadingLine(text: id == nil ? "Loading" : "Loading the routine", width: 40)
            case .missing: unavailable("That routine is not here any more.")
            case .failed(let why): unavailable(why)
            case .ready(let baseline):
                if let draft { RoutineFields(draft: draft, baseline: baseline, id: id, loaded: loaded) }
            }
        }
        .pageHeader(heading, back: "Routines", goBack: { model.navigator.show(page: "routines") { RoutinesScreen() } })
        .ghostScreen()
        .task(id: id) { await open() }
    }

    private var heading: String {
        guard let id else { return "New routine" }
        return model.routines.routine(id)?.title ?? "Routine"
    }

    private func unavailable(_ text: String) -> some View {
        ListFailure(text: text, button: "Back to routines", ruled: false, width: 40) { model.navigator.show(page: "routines") { RoutinesScreen() } }
    }

    private func open() async {
        let store = model.routines
        guard let id else {
            draft = RoutineDraft(home: startFolder)
            load = .ready(nil)
            return
        }
        if store.routines == nil { await store.refresh() }
        guard let routine = store.routine(id) else {
            load = store.routines == nil ? .failed("Could not load routines: \(store.failure ?? "no answer")") : .missing
            return
        }
        do {
            guard let client = model.client else { return }
            let prompt = try await client.routinePrompt(id: id)
            draft = RoutineDraft(routine, prompt: prompt)
            loaded = prompt
            load = .ready(RoutineBaseline(routine, prompt: prompt))
        } catch {
            load = .failed(error.localizedDescription)
        }
    }
}

private enum Focus: String, Hashable { case title, heading, cron, jitterSeconds, cwd, model, effort, mode, account, file, prompt }

private struct RoutineFields: View {
    @Environment(AppModel.self) private var model
    @State var draft: RoutineDraft
    let baseline: RoutineBaseline?
    let id: String?
    let loaded: RoutinePrompt
    @State private var problems: [String: String] = [:]
    @State private var notice: String?
    @State private var saving = false
    @State private var deleting = false
    @State private var preview = Preview.idle
    @State private var accounts: [Account] = []
    @FocusState private var focus: Focus?

    private enum Preview: Equatable { case idle, fires([LocalTime]), never, problem(String) }
    private struct PreviewKey: Equatable { var cron: String; var jitter: String }

    private var store: RoutinesStore { model.routines }
    private var adding: Bool { id == nil }
    private var files: Bool { store.features.routineFiles }
    private var jitter: Int? { jitterOf(draft.jitterSeconds) }
    private var fileMode: Bool { files && draft.promptKind == .file }
    // The read error belongs to the prompt as loaded, so it goes once the person has changed what it describes.
    private var loadedUnchanged: Bool {
        guard files else { return true }
        guard let baseline else { return false }
        return fileMode ? baseline.kind == .file && draft.file == baseline.file : baseline.kind == .text && draft.prompt == baseline.prompt
    }
    private var offersAccount: Bool {
        store.features.accountPins && (!(baseline?.routine.account ?? "").isEmpty || accounts.count > 1)
    }

    init(draft: RoutineDraft, baseline: RoutineBaseline?, id: String?, loaded: RoutinePrompt) {
        _draft = State(initialValue: draft)
        (self.baseline, self.id, self.loaded) = (baseline, id, loaded)
    }

    var body: some View {
        FlatForm(spacing: 20 * GhostMetrics.current.scale, maxWidth: routineFormWidth) {
            if !store.featuresLoaded {
                if let failure = store.featuresFailure {
                    Label("Could not check what this server supports, so Save waits until it answers. \(failure)", systemImage: "exclamationmark.triangle.fill")
                        .font(.geist(14)).foregroundStyle(Color.ghost.destructive)
                } else {
                    Label("Still asking the server what it offers. Save waits for the answer.", systemImage: "hourglass").ghostMuted()
                }
            }
            FormField(label: "Title", message: problems["title"]) {
                TextField("", text: $draft.title).accessibilityLabel("Title").ghostInput(invalid: problems["title"] != nil).phoneField($focus, .title)
            }
            if store.features.routineHeadings {
                FormField(label: "Group", hint: "Routines with the same group show under one heading in Home. Leave it empty for none.", message: problems["heading"]) {
                    SuggestField(label: "Group", text: $draft.heading, options: headingNames(store.routines ?? []), invalid: problems["heading"] != nil, focus: $focus, tag: .heading)
                }
            }
            FormField(label: "Schedule", hint: "Five fields: minute, hour, day of the month, month and day of the week, \(serverZoneWords). For example 30 7 * * 1-5.",
                      message: problems["cron"] ?? previewProblem) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Schedule", text: $draft.cron, prompt: Text("30 7 * * 1-5")).labelsHidden().autocorrectionDisabled().ghostInput(mono: true, invalid: problems["cron"] != nil).phoneField($focus, .cron)
                    previewView
                }
            }
            FormField(label: "Jitter in seconds", hint: "Added to every fire time, so runs do not all start on the minute.",
                      message: problems["jitterSeconds"] ?? (jitter == nil ? jitterProblem : nil)) {
                TextField("Jitter in seconds", text: $draft.jitterSeconds).labelsHidden().ghostInput(invalid: problems["jitterSeconds"] != nil).phoneField($focus, .jitterSeconds).frame(maxWidth: 10 * GhostMetrics.current.rem)
            }
            FormField(label: "Folder", hint: "The full path of the folder each run starts in.", message: problems["cwd"]) {
                TextField("", text: $draft.cwd).accessibilityLabel("Folder").noAutoCaps().ghostInput(mono: true, invalid: problems["cwd"] != nil).phoneField($focus, .cwd)
            }
            FieldGrid {
                FormField(label: "Model", message: problems["model"]) {
                    ChoicePicker(label: "Model", value: $draft.model, choices: modelChoices(current: baseline?.routine.model)).focused($focus, equals: .model)
                }
                FormField(label: "Effort", message: problems["effort"]) {
                    ChoicePicker(label: "Effort", value: $draft.effort, choices: effortChoices(current: baseline?.routine.effort)).focused($focus, equals: .effort)
                }
                FormField(label: "Permission mode", message: problems["mode"]) {
                    ChoicePicker(label: "Permission mode", value: $draft.mode, choices: modeChoices(current: baseline?.routine.mode)).focused($focus, equals: .mode)
                }
            }
            Text(defaultFollowsNote).ghostMuted(hintSize).fixedSize(horizontal: false, vertical: true).padding(.top, -0.75 * GhostMetrics.current.rem)
            if offersAccount {
                FormField(label: "Account", hint: "\(accountPickNote) \(chromeNote(accounts))", message: problems["account"]) {
                    ChoicePicker(label: "Account", value: $draft.account, choices: accountChoices(accounts, current: baseline?.routine.account)).focused($focus, equals: .account)
                }
            }
            promptSection
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0.75 * GhostMetrics.current.rem) {
                    FieldLabel(text: "Run on its schedule")
                    Toggle("Run on its schedule", isOn: $draft.enabled).toggleStyle(.switch).labelsHidden().tint(Color.ghost.primary)
                }
                Text(adding ? "A new routine starts counting from the moment it is on." : "Off keeps the routine here without running it.")
                    .ghostMuted(hintSize).fixedSize(horizontal: false, vertical: true)
            }
            if let notice { Notice(text: notice, size: labelSize) }
            FormButtons(canDelete: !adding, saving: saving, canSave: store.featuresLoaded, delete: { deleting = true }, cancel: leave, save: { Task { await save() } })
        }
        .disabled(saving)
        .noteBar(belowContent: true)
        .task(id: PreviewKey(cron: draft.cron, jitter: draft.jitterSeconds)) { await refreshPreview() }
        .task { await loadPickers() }
        .alert("Delete routine “\(baseline?.routine.title ?? draft.title)”?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Delete routine", role: .destructive) { Task { await delete() } }
        } message: {
            Text(baseline.map { deleteDetail($0.routine) } ?? "")
        }
        .onChange(of: draft) { old, new in clearProblems(old, new) }
    }

    // MARK: Prompt

    @ViewBuilder private var promptSection: some View {
        let was = baseline?.kind
        // The read error belongs to the prompt as loaded, so it shows only until the person changes what it describes.
        let message = fileMode ? problems["file"] ?? (loadedUnchanged ? loaded.error : nil) : problems["prompt"] ?? (loadedUnchanged ? loaded.error : nil)
        if files {
            VStack(alignment: .leading, spacing: 0.4 * GhostMetrics.current.rem) {
                // The page's legend sits outside the fieldset's grid, so no gap comes between it and the choices on the Mac.
                VStack(alignment: .leading, spacing: macOr(0, 0.4 * GhostMetrics.current.rem)) {
                    FieldLabel(text: "Prompt").accessibilityAddTraits(.isHeader)
                    PhoneRadios(selection: $draft.promptKind, options: [("GhostShell's own text", .text), ("A prompt file", .file)])
                }
                if fileMode {
                    TextField("", text: $draft.file, prompt: Text("/Users/you/prompts/daily-scrum.md")).accessibilityLabel("Full path of the prompt file").noAutoCaps()
                        .ghostInput(mono: true, invalid: problems["file"] != nil).phoneField($focus, .file)
                } else {
                    promptEditor(label: "Prompt text")
                }
                Text(promptHint(draft.promptKind, was: was)).ghostMuted(hintSize).fixedSize(horizontal: false, vertical: true)
                if let message { FieldMessage(text: message) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        } else {
            FormField(label: "Prompt", hint: adding ? "GhostShell keeps the prompt in its own folder." : promptSource(loaded), message: message) {
                promptEditor(label: "Prompt")
            }
        }
    }

    private func promptEditor(label: String) -> some View {
        TextEditor(text: $draft.prompt)
            .disabled(!store.featuresLoaded)
            .ghostEditor(invalid: problems["prompt"] != nil)
            .focused($focus, equals: .prompt)
            .accessibilityLabel(label)
    }

    // MARK: Preview

    private var previewProblem: String? {
        guard case .problem(let text) = preview, !draft.cron.trimmingCharacters(in: .whitespaces).isEmpty, jitter != nil else { return nil }
        return text
    }

    @ViewBuilder private var previewView: some View {
        let cron = draft.cron.trimmingCharacters(in: .whitespaces)
        if !cron.isEmpty {
            VStack(alignment: .leading, spacing: macOr(0.15 * GhostMetrics.current.rem, 2)) {
                if let words = scheduleWords(cron, jitterSeconds: jitter ?? 0) { Text(words).font(.geist(labelSize)).foregroundStyle(Color.ghost.foreground).rowLine(14) }
                switch preview {
                case .fires(let times):
                    // Non-breaking spaces, so a narrow form wraps only between times. Two mono spaces are the page's 0.9rem gap.
                    let gap = macOr("  ", "   ")
                    Text("Next\(gap)\(times.map { fireTime($0).replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: gap))")
                        .font(.geistMono(0.75 * GhostMetrics.current.rem)).foregroundStyle(Color.ghost.mutedForeground).rowLine(12)
                case .never where jitter != nil:
                    Text("This schedule never fires.").font(.geist(labelSize)).foregroundStyle(Color.ghost.foreground).rowLine(14)
                default: EmptyView()
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // A change of text restarts this task, which drops the older call; the check after the await drops a late answer that was already on its way.
    private func refreshPreview() async {
        let cron = draft.cron.trimmingCharacters(in: .whitespaces)
        guard !cron.isEmpty, let jitter, let client = model.client else { preview = .idle; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let answer = try await client.schedulePreview(cron: cron, jitterSeconds: jitter)
            guard !Task.isCancelled else { return }
            if let problem = answer.problem, !problem.isEmpty { preview = .problem(problem) } else { preview = answer.next.isEmpty ? .never : .fires(answer.next) }
        } catch {
            if !Task.isCancelled { preview = .problem(error.localizedDescription) }
        }
    }

    private func loadPickers() async {
        guard let client = model.client else { return }
        // The server's own home is its first folder, which a phone has no other way to know.
        if adding, let home = try? await client.folders().first, draft.cwd.isEmpty { draft.cwd = home }
        if store.features.accountPins { accounts = (try? await client.accounts())?.accounts ?? [] }
    }

    // MARK: Save and delete

    // Editing a field clears its own message, as the page does.
    private func clearProblems(_ old: RoutineDraft, _ new: RoutineDraft) {
        guard !problems.isEmpty else { return }
        let changed: [(String, Bool)] = [("title", old.title != new.title), ("heading", old.heading != new.heading), ("cron", old.cron != new.cron),
            ("jitterSeconds", old.jitterSeconds != new.jitterSeconds), ("cwd", old.cwd != new.cwd), ("model", old.model != new.model),
            ("effort", old.effort != new.effort), ("mode", old.mode != new.mode), ("account", old.account != new.account),
            ("file", old.file != new.file || old.promptKind != new.promptKind), ("prompt", old.prompt != new.prompt || old.promptKind != new.promptKind)]
        for (key, did) in changed where did { problems[key] = nil }
    }

    private func refuse(_ error: GhostShellError) {
        let fields = error.fields(in: routineFields)
        if fields.isEmpty { notice = error.localizedDescription; return }
        notice = nil
        problems = Dictionary(uniqueKeysWithValues: fields.map { ($0.field, $0.sentence) })
        focus = Focus(rawValue: fields[0].field)
    }

    private func save() async {
        guard !saving, let client = model.client else { return }
        // The form turns disabled while it saves, and on iOS 27 a focused field that turns disabled is refocused on every frame, so focus goes first.
        #if os(iOS)
        focus = nil
        #endif
        saving = true
        defer { saving = false }
        notice = nil
        problems = draft.localProblems
        if !problems.isEmpty { focus = .jitterSeconds; return }
        do {
            let body = draft.request(against: baseline)
            if baseline != nil, body.isEmpty { leave(); return }
            if let id { try await client.editRoutine(id: id, body) } else { try await client.addRoutine(body) }
            store.say(RoutineNote(text: "\(adding ? "Added" : "Saved") “\(draft.title.trimmingCharacters(in: .whitespaces))”."))
            await store.wrote()
            leave()
        } catch let error as GhostShellError {
            refuse(error)
        } catch {
            notice = error.localizedDescription
        }
    }

    private func delete() async {
        guard let routine = baseline?.routine else { return }
        if await store.delete(routine) { leave() }
    }

    private func leave() { model.navigator.show(page: "routines") { RoutinesScreen() } }
}
