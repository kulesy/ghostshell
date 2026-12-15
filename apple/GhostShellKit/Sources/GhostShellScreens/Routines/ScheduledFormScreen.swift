import GhostShellKit
import SwiftUI

/// The scheduled session form, for a new one (`id` nil) or an edit of a pending one. An edit sends only what changed, and the time to the minute.
struct ScheduledFormScreen: View {
    @Environment(AppModel.self) private var model
    let id: String?

    private enum Load { case loading, ready(ScheduledSummary?), missing, failed(String), settled(String), unsupported }
    @State private var load = Load.loading

    /// The page heads an edit with the entry's own title (`scheduled.js:192`).
    private var heading: String {
        guard let id else { return "Schedule a session" }
        return model.routines.scheduled?.first { $0.id == id }?.title ?? "Scheduled session"
    }

    var body: some View {
        Group {
            switch load {
            case .loading: LoadingLine(text: "Loading the scheduled session", width: 40)
            case .missing: unavailable("That scheduled session is not here any more.")
            case .failed(let why), .settled(let why): unavailable(why)
            // The page says this before it draws any form (`ScheduledPane` in scheduled.js).
            case .unsupported: ListFailure(text: "This GhostShell does not have scheduled sessions.", ruled: false)
            case .ready(let was): ScheduledFields(was: was, zone: model.routines.serverZone ?? .current)
            }
        }
        .pageHeader(heading, back: "Scheduled", backName: "scheduled sessions", goBack: { model.navigator.show(page: "scheduled") { ScheduledScreen() } })
        .ghostScreen()
        .task(id: id) { await open() }
    }

    private func unavailable(_ text: String) -> some View {
        ListFailure(text: text, button: "Back to scheduled sessions", ruled: false, width: 40) { model.navigator.show(page: "scheduled") { ScheduledScreen() } }
    }

    private func open() async {
        let store = model.routines
        if store.scheduled == nil { await store.refresh() }
        if store.featuresLoaded && !store.features.scheduled { load = .unsupported; return }
        guard let id else { load = .ready(nil); return }
        guard let s = store.scheduled?.first(where: { $0.id == id }) else {
            load = store.scheduled == nil ? .failed("Could not load scheduled sessions: \(store.scheduledFailure ?? "no answer")") : .missing
            return
        }
        load = s.isPending ? .ready(s) : .settled("\(s.title) is \(s.status), so it can no longer be changed.")
    }
}

private enum Focus: String, Hashable { case title, at, cwd, model, effort, mode, group, prompt }

private struct ScheduledFields: View {
    @Environment(AppModel.self) private var model
    let was: ScheduledSummary?
    @State private var draft: ScheduledDraft
    @State private var problems: [String: String] = [:]
    @State private var notice: String?
    @State private var saving = false
    @State private var deleting = false
    @FocusState private var focus: Focus?

    init(was: ScheduledSummary?, zone: TimeZone) {
        self.was = was
        _draft = State(initialValue: was.map { ScheduledDraft($0) } ?? ScheduledDraft(home: startFolder, zone: zone))
    }

    private var store: RoutinesStore { model.routines }

    var body: some View {
        FlatForm(spacing: 20 * GhostMetrics.current.scale, maxWidth: routineFormWidth) {
            FormField(label: "Title", hint: "The session is called this.", message: problems["title"]) {
                TextField("", text: $draft.title).accessibilityLabel("Title").ghostInput(invalid: problems["title"] != nil, scale: GhostMetrics.current.scale).phoneField($focus, .title)
            }
            FormField(label: "Date and time", hint: "In the GhostShell server's time zone. If GhostShell is off then, it starts as soon as it is back, unless that is more than 12 hours late.",
                      message: problems["at"]) {
                DatePicker("Date and time", selection: $draft.at, displayedComponents: [.date, .hourAndMinute]).labelsHidden().phoneField().tint(Color.ghost.primary)
                    .environment(\.timeZone, draft.zone).focused($focus, equals: .at)
                    // The page caps the box at 16rem (`.scheduled-at`).
                    .frame(maxWidth: macOr(16 * GhostMetrics.current.rem, nil), alignment: .leading)
            }
            FormField(label: "Folder", hint: "The full path of the folder the session starts in.", message: problems["cwd"]) {
                TextField("", text: $draft.cwd).accessibilityLabel("Folder").noAutoCaps().ghostInput(mono: true, invalid: problems["cwd"] != nil, scale: GhostMetrics.current.scale).phoneField($focus, .cwd)
            }
            FieldGrid {
                FormField(label: "Model", message: problems["model"]) {
                    ChoicePicker(label: "Model", value: $draft.model, choices: modelChoices(current: was?.model)).focused($focus, equals: .model)
                }
                FormField(label: "Effort", message: problems["effort"]) {
                    ChoicePicker(label: "Effort", value: $draft.effort, choices: effortChoices(current: was?.effort)).focused($focus, equals: .effort)
                }
                FormField(label: "Permission mode", message: problems["mode"]) {
                    ChoicePicker(label: "Permission mode", value: $draft.mode, choices: modeChoices(current: was?.mode)).focused($focus, equals: .mode)
                }
            }
            Text(defaultFollowsNote).ghostMuted(hintSize).fixedSize(horizontal: false, vertical: true).padding(.top, -0.75 * GhostMetrics.current.rem)
            FormField(label: "Group", hint: "The session goes into this group when it starts. With none it starts on Home.", message: problems["group"]) {
                ChoicePicker(label: "Group", value: $draft.group, choices: groupChoices(model.index?.groups ?? [], current: was?.group)).focused($focus, equals: .group)
            }
            FormField(label: "Prompt", hint: "GhostShell sends it as the session's first message, with a note that nobody is there to answer.", message: problems["prompt"]) {
                TextEditor(text: $draft.prompt)
                    .ghostEditor(invalid: problems["prompt"] != nil)
                    .focused($focus, equals: .prompt)
                    .accessibilityLabel("Prompt")
            }
            if let notice { Notice(text: notice, size: labelSize) }
            FormButtons(canDelete: was != nil, saving: saving, delete: { deleting = true }, cancel: leave, save: { Task { await save() } })
        }
        .disabled(saving)
        .noteBar(belowContent: true)
        .task {
            // The server's own home is its first folder, which a phone has no other way to know.
            guard was == nil, let home = try? await model.client?.folders().first else { return }
            if draft.cwd.isEmpty { draft.cwd = home }
        }
        .alert("Delete scheduled session “\(was?.title ?? draft.title)”?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Delete scheduled session", role: .destructive) { Task { if let was, await store.delete(was) { leave() } } }
        } message: {
            Text(was.map { deleteDetail($0) } ?? "")
        }
        .onChange(of: draft) { old, new in
            guard !problems.isEmpty else { return }
            let changed: [(String, Bool)] = [("title", old.title != new.title), ("at", old.at != new.at), ("cwd", old.cwd != new.cwd), ("model", old.model != new.model),
                ("effort", old.effort != new.effort), ("mode", old.mode != new.mode), ("group", old.group != new.group), ("prompt", old.prompt != new.prompt)]
            for (key, did) in changed where did { problems[key] = nil }
        }
    }

    private func save() async {
        guard !saving, let client = model.client else { return }
        saving = true
        defer { saving = false }
        notice = nil
        problems = [:]
        let body = draft.request(against: was)
        if was != nil, body.isEmpty { leave(); return }
        do {
            if let was { try await client.editScheduled(id: was.id, body) } else { try await client.addScheduled(body) }
            store.say(RoutineNote(text: "\(was == nil ? "Scheduled" : "Saved") “\(draft.title.trimmingCharacters(in: .whitespaces))”."))
            await store.wrote()
            leave()
        } catch let error as GhostShellError {
            let fields = error.fields(in: scheduledFields)
            if fields.isEmpty { notice = error.localizedDescription; return }
            problems = Dictionary(uniqueKeysWithValues: fields.map { ($0.field, $0.sentence) })
            focus = Focus(rawValue: fields[0].field)
        } catch {
            notice = error.localizedDescription
        }
    }

    private func leave() { model.navigator.show(page: "scheduled") { ScheduledScreen() } }
}
