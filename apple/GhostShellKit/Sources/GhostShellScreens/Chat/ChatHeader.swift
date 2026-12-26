import GhostShellKit
import SwiftUI

/// The page's chat head, fixed above the thread: the name, a line of mono under it, the tools and the lamp. A phone draws it as the page does at its width.
struct ChatHeader: View {
    @Environment(AppModel.self) private var app
    @Environment(ChatModel.self) private var model
    let title: String
    /// A group's own chat is not a row, so it has nothing to archive.
    let archivable: Bool
    #if os(iOS)
    /// What the Sub sessions panel remembers, for the button's dot.
    let cards: GroupCards?
    /// Opens the Sub sessions panel. Nil where there is nothing under this chat, or the panel is already beside it.
    let openSubs: (@MainActor () -> Void)?
    /// Something fills the screen over the chat, with its own way out.
    let covered: Bool
    /// The new name while it is typed.
    @State private var renaming: String?
    @State private var saving = false
    /// The server's home folder, which the line of mono leaves unnamed.
    @State private var home = startFolder
    #endif
    @State private var found: Bool?
    /// The header's own press waits for its note, so a failure from it shows here and not one from the sidebar.
    @State private var pressed = false
    @State private var failure: OrganiseModel.Note?

    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let chat = model.chat
        // A chat the list does not hold, such as an archived one, takes its name from its own session.
        let shown = title.isEmpty ? chat.session.title : title
        head(chat, named: shown)
            .task(id: archivable && unlisted) { await lookUpArchived(archivable && unlisted) }
    }

    #if os(macOS)
    private func head(_ chat: ChatContext, named shown: String) -> some View {
        HStack(alignment: .center, spacing: 0.75 * Self.rem) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: shown.isEmpty ? "Untitled" : shown).font(.geist(Self.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                Text(verbatim: subtitle(chat)).font(.geistMono(0.75 * Self.rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0.5 * Self.rem) {
                if archivable { archiveButton(chat, named: shown) }
                AgentsButton()
                // A group's own chat never gets a terminal, and one opened as a plain session says so once it loads.
                TerminalToggle(chat: chat, holdsPlace: archivable)
                ChatLamp(state: lampState(chat)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Self.rem).padding(.vertical, 0.65 * Self.rem)
        .frame(maxWidth: .infinity)
        .background(Color.ghost.background)
        .overlay(alignment: .bottom) { Hairline() }
        // NOTE: [20 Dec 2026] EK - The sidebar's note draws under the list, so a failed press is also an alert here.
        // Remove it once https://github.com/kulesy/ghostshell/pull/322 moves the note to the window's corner.
        .onChange(of: app.organise?.note?.id) {
            guard pressed, let note = app.organise?.note else { return }
            pressed = false
            if note.problem { failure = note }
        }
        .alert("That did not work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { note in
            if let undo = note.undo { Button(note.undoLabel) { pressed = true; undo() } }
            Button("OK", role: .cancel) {}
        } message: { Text($0.text) }
    }
    #else
    private func head(_ chat: ChatContext, named shown: String) -> some View {
        PhoneHeader(goBack: { app.navigator.clear() }, meta: subtitle(chat), metaID: "chat-meta", swipesBack: !covered) {
            titleArea(chat, named: shown)
        } tools: {
            tools(chat, named: shown)
        }
        // The server's home is the first of its folders.
        .task { if let first = (try? await app.client?.folders())?.first { home = first } }
    }

    @ViewBuilder private func titleArea(_ chat: ChatContext, named shown: String) -> some View {
        if let noun = renames, renaming != nil {
            renameField(chat, noun: noun, was: shown)
        } else {
            PhoneTitle(text: shown.isEmpty ? "Session" : shown, identifier: "chat-title", renameLabel: "Rename \(renames ?? "")", rename: startRename(shown))
        }
    }

    private func renameField(_ chat: ChatContext, noun: String, was shown: String) -> PhoneRenameField {
        let text = Binding<String>(get: { renaming ?? "" }, set: { renaming = $0 })
        let limit = noun == "group" ? OrganiseRules.nameMax : OrganiseRules.titleMax
        return PhoneRenameField(label: "\(noun.capitalized) name", limit: limit, text: text, save: { save(chat, was: shown) }, cancel: { renaming = nil })
    }

    private func startRename(_ shown: String) -> (() -> Void)? {
        if renames == nil { return nil }
        return { renaming = shown }
    }

    @ViewBuilder private func tools(_ chat: ChatContext, named shown: String) -> some View {
        ChatSlots.fileToolbar(chat).labelStyle(.iconOnly).buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
        if archivable { archiveButton(chat, named: shown) }
        AgentsButton()
        if let openSubs { SubsButton(sessionID: chat.sessionID, cards: cards, open: openSubs) }
        TerminalToggle(chat: chat, holdsPlace: archivable)
        ChatLamp(state: lampState(chat)).accessibilityHidden(true)
    }

    /// The group whose own chat this is.
    private var group: GroupTarget? { GroupRules.groupOfChat(app.index, model.chat.sessionID) }

    /// What the pencil renames. A section's name is fixed, and a server without group rename keeps a group's.
    private var renames: String? {
        switch model.chat.groupKind {
        case .none: "session"
        case "Group"?: app.index?.features?.groupRename == true && group != nil ? "group" : nil
        default: nil
        }
    }

    /// Sends the new name, as the page does: an empty or unchanged one cancels, and a failure says why and keeps the field.
    private func save(_ chat: ChatContext, was shown: String) {
        guard let draft = renaming, !saving, let client = app.client else { return }
        let name = OrganiseRules.clean(draft)
        guard !name.isEmpty, name != shown else {
            renaming = nil
            return
        }
        let groupID = chat.groupKind == nil ? nil : group?.id
        saving = true
        Task {
            do {
                if let groupID {
                    try await client.renameGroup(groupID, name: name)
                } else {
                    try await client.renameSession(chat.sessionID, title: name)
                    chat.session.title = name
                }
                await app.refreshIndex()
                renaming = nil
            } catch {
                app.organise?.say(error.localizedDescription, problem: true)
            }
            saving = false
        }
    }
    #endif

    /// The list is loaded and does not hold this chat.
    private var unlisted: Bool { app.index.map { OrganiseRules.find($0, model.chat.sessionID) == nil } ?? false }

    /// Archive, Stop and archive or Unarchive, run by the sidebar row's own path so the question, the note and its Undo are the row's.
    /// Nothing is drawn until the sidebar's model exists and it is known whether a chat the list does not hold is archived, as the page does.
    @ViewBuilder
    private func archiveButton(_ chat: ChatContext, named: String) -> some View {
        let row = app.index.flatMap { OrganiseRules.find($0, chat.sessionID) }
        if let index = app.index, let organise = app.organise, let archived = OrganiseRules.isArchived(listed: row != nil, found: found) {
            let running = chat.status?.state == .working || chat.status?.state == .waiting
            let below = row.map { OrganiseRules.subsRunning(OrganiseRules.every(index), $0.id) } ?? 0
            let label = OrganiseRules.archiveLabel(archived: archived, running: running, below: below)
            Button {
                pressed = true
                if archived {
                    organise.unarchive([chat.sessionID], name: named.isEmpty ? "Untitled" : named, retry: "Try again")
                } else {
                    // A chat the list has not picked up yet is archived by its id, as the page does.
                    organise.archive(row ?? SessionRow(id: chat.sessionID, title: named), asksFirst: true, running: running)
                }
            } label: {
                PageIcon(archived ? .archiveRestore : .archive)
            }
            .buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
            .help(label)
            .accessibilityLabel(label)
        }
    }

    /// The list holds no archived session, so a chat it does not hold is looked up in `api/archived`. Nil until that answers.
    private func lookUpArchived(_ look: Bool) async {
        found = nil
        guard look, let list = try? await app.client?.archivedSessions() else { return }
        found = list.contains { $0.id == model.chat.sessionID }
    }

    /// The folder, branch, routine, model and effort, as the page joins them.
    private func subtitle(_ chat: ChatContext) -> String {
        let session = chat.session
        let modelLabel = (chat.status?.shownModel ?? chat.status?.model).map { ComposerOptions.modelName($0) }
        let settings = [modelLabel, chat.status?.effort.map { "\($0) effort" }].compactMap { $0 }.joined(separator: ", ")
        #if os(iOS)
        // The home folder has no name, and the page drops an empty part.
        let named = SidebarOutline.folderName(session.cwd, home: home)
        let folder = named.isEmpty ? nil : named
        #else
        let folder = session.cwd.isEmpty ? nil : SidebarOutline.folderName(session.cwd)
        #endif
        var place = [folder, session.branch.isEmpty ? nil : session.branch, session.routine.map { "\($0) routine" }]
        #if os(iOS)
        // A group's own chat says what it is in place of where it runs, as the page does.
        if let kind = chat.groupKind { place = ["\(kind) session"] }
        #endif
        // The page joins with two spaces, which HTML draws as one.
        return (place + [settings.isEmpty ? nil : settings]).compactMap { $0 }.joined(separator: " ")
    }

    private func lampState(_ chat: ChatContext) -> String {
        switch chat.status?.state {
        case .working: "working"
        case .waiting: "waiting"
        default: chat.status?.outside != nil ? "working" : "idle"
        }
    }
}

/// The page's robot, drawn on a 24 unit grid.
private struct BotShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.move(to: p(12, 8)); path.addLine(to: p(12, 4)); path.addLine(to: p(8, 4))
        path.addRoundedRect(in: CGRect(x: rect.minX + 4 * s, y: rect.minY + 8 * s, width: 16 * s, height: 12 * s), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        for (a, b) in [((2, 14), (4, 14)), ((20, 14), (22, 14)), ((15, 13), (15, 15)), ((9, 13), (9, 15))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
            path.move(to: p(a.0, a.1)); path.addLine(to: p(b.0, b.1))
        }
        return path
    }
}

/// The page's dot on the corner of a tool.
private struct ToolMark: View {
    let color: Color
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        Circle().fill(color).frame(width: 0.5 * Self.rem, height: 0.5 * Self.rem)
            .overlay(Circle().stroke(Color.ghost.background, lineWidth: 2))
            .padding(0.3125 * Self.rem).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The subagents the session has started, opened from the head. A green dot shows while one runs.
private struct AgentsButton: View {
    @Environment(ChatModel.self) private var model
    @State private var open = false
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let agents = model.agents
        if !agents.isEmpty {
            let summary = ChatAgents.summaryLine(agents)
            Button { open.toggle() } label: {
                BotShape().stroke(style: StrokeStyle(lineWidth: 2 * Self.rem / 24, lineCap: .round, lineJoin: .round)).frame(width: Self.rem, height: Self.rem)
            }
            .buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
            .overlay(alignment: .topTrailing) {
                if !ChatAgents.parts(agents).running.isEmpty { ToolMark(color: Color.ghost.success) }
            }
            .help("Subagents, \(summary)")
            .accessibilityLabel("Subagents, \(summary)")
            .accessibilityValue(open ? "expanded" : "collapsed")
            #if os(macOS)
            .popover(isPresented: $open, arrowEdge: .bottom) { AgentList(agents: agents).padding(12).frame(minWidth: 320) }
            #else
            .sheet(isPresented: $open) { AgentSheet() }
            #endif
        }
    }
}

#if os(iOS)
/// The page's list-tree button for the sessions under this chat, with an orange dot while any waits on the owner.
private struct SubsButton: View {
    @Environment(AppModel.self) private var app
    let sessionID: String
    let cards: GroupCards?
    let open: @MainActor () -> Void

    var body: some View {
        if let index = app.index {
            let needs = cards?.needs(in: GroupRules.scope(index, chat: sessionID)) ?? []
            let roll = GroupRules.tally(GroupRules.counted(index, chat: sessionID, needs: needs))
            let waiting = roll.needs > 0 ? ", \(roll.needs) \(GroupRules.waiting)" : ""
            let name: String = "Sub sessions: \(roll.total)\(waiting)"
            Button(action: open) { PageIcon(.listTree) }
                .buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
                .overlay(alignment: .topTrailing) {
                    if roll.needs > 0 { ToolMark(color: Color.ghost.warning) }
                }
                .accessibilityLabel(name)
                // The dot counts pull requests that wait on the owner, which the list does not carry.
                .task(id: "\(app.visible)|\(cards != nil)") {
                    while app.visible {
                        if let index = app.index { await cards?.readPulls(index, chat: sessionID) }
                        guard await pause(60) else { return }
                    }
                }
        }
    }
}
#endif
