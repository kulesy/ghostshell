import GhostShellKit
import SwiftUI

/// The page's chat head, fixed above the thread: the name, a line of mono under it, the tools and the lamp. A phone draws it as the page does at its width.
struct ChatHeader: View {
    @Environment(AppModel.self) private var app
    @Environment(ChatModel.self) private var model
    let title: String
    /// A group's own chat is not a row, so it has nothing to archive.
    let archivable: Bool
    /// "Group" or "Section" for a group's own chat, which the line under the name says in place of the folder.
    var kind: String?
    var renamer: ChatRenamer?
    var remote: RemoteHost?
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
                ChatTitle(title: shown.isEmpty ? "Untitled" : shown, renamer: renamer)
                // The page's meta line is 0.75rem at a 1.35 line height.
                Text(verbatim: subtitle(chat)).font(.geistMono(0.75 * Self.rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
                    .frame(height: 0.75 * 1.35 * Self.rem)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            // The page's 0.5rem gap less the -0.25rem margin on each `.chat-tools .btn`.
            HStack(spacing: 0.25 * Self.rem) {
                if archivable { archiveButton(chat, named: shown) }
                if remote == nil { SubsButton(chat: chat) }
                AgentsButton(chat: chat)
                // The page keeps the button's empty slot in every chat on this computer but a group's, whether or not it has a terminal.
                if remote == nil { TerminalToggle(chat: chat, holdsPlace: archivable) }
                ChatLamp(state: lampState(chat)).accessibilityHidden(true)
            }
        }
        // The page's 1px border sits below its padding, so the hairline adds its own point.
        .padding(.horizontal, Self.rem).padding(.top, 0.65 * Self.rem).padding(.bottom, 0.65 * Self.rem + 1)
        .frame(maxWidth: .infinity)
        .background(Color.ghost.background)
        .overlay(alignment: .bottom) { Hairline() }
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
        // A linked computer's session has no files, terminal or sub sessions here.
        if remote == nil { ChatSlots.fileToolbar(chat).labelStyle(.iconOnly).buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true)) }
        if archivable { archiveButton(chat, named: shown) }
        AgentsButton(chat: chat)
        if remote == nil, let openSubs { PhoneSubsButton(sessionID: chat.sessionID, cards: cards, open: openSubs) }
        if remote == nil { TerminalToggle(chat: chat, holdsPlace: archivable) }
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
            // A linked computer's session cannot be stopped from here, so it is only ever archived.
            let running = remote == nil && (chat.status?.state == .working || chat.status?.state == .waiting)
            let below = row.map { OrganiseRules.subsRunning(OrganiseRules.every(index), $0.id) } ?? 0
            let label = OrganiseRules.archiveLabel(archived: archived, running: running, below: below)
            Button {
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
        if let remote { return "Runs on \(remote.computer)" }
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
        // A group's own chat says what it is in place of where it runs, as the page does.
        if let kind { place = ["\(kind) session"] }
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

/// The page's `.chat-name`: the title, which opens a field in place when it is clicked, and a pencil that shows on hover or keyboard focus.
/// Return saves, Escape cancels, and leaving the field saves a changed name. A refusal comes back as a toast and leaves the field open.
private struct ChatTitle: View {
    let title: String
    let renamer: ChatRenamer?
    @Environment(\.chatToast) private var toast
    @State private var renaming = false
    @State private var hovering = false
    @State private var saving = false
    @State private var refocus = false
    @State private var windowWidth: CGFloat = 1000
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var fieldFocused: Bool
    @FocusState private var pencilFocused: Bool

    private static let rem = GhostMetrics.current.rem

    #if os(macOS)
    // The page's `.name-form .input` from 48rem across: 0.875rem text, a 2px ring, its cut corners, and in dark its input colour at 30%.
    @Environment(\.colorScheme) private var scheme
    private static let fieldFont = Font.geist(0.875 * rem)
    private static let ringWidth: CGFloat = 2
    private var box: GhostShape { GhostShape(GhostRadius.md) }
    private var tint: Color { scheme == .dark ? Color.ghost.input.opacity(0.3) : .clear }
    private var fill: Color { tint }
    #else
    private static let fieldFont = Font.geist(rem)
    private static let ringWidth: CGFloat = 1
    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: GhostRadius.md) }
    private var tint: Color { .clear }
    private var fill: Color { Color.ghost.background }
    #endif

    var body: some View {
        HStack(spacing: 0) {
            if renaming, let renamer {
                field(renamer)
            } else {
                Text(verbatim: title).font(.geist(Self.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                    .onTapGesture { if renamer != nil { open() } }
                if let renamer { pencil(renamer) }
            }
        }
        .frame(minHeight: renamer == nil ? nil : 1.75 * Self.rem)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { windowWidth = $0 }
        .onChange(of: renamer == nil) { _, gone in if gone { renaming = false } }
        .onChange(of: renaming) { _, now in
            guard !now, refocus else { return }
            refocus = false
            Task { @MainActor in pencilFocused = true }
        }
    }

    private func open() {
        text = title
        saving = false
        renaming = true
    }

    /// The page shows the pencil on hover or focus from 48rem across, and always below that.
    private func pencil(_ renamer: ChatRenamer) -> some View {
        Button(action: open) {
            PageIcon(.pencil, size: 0.75 * Self.rem).frame(width: 1.5 * Self.rem, height: 1.5 * Self.rem).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Clear rather than opacity 0, which SwiftUI drops from keyboard focus and accessibility.
        .foregroundStyle(hovering || pencilFocused || windowWidth < 48 * Self.rem ? Color.ghost.foreground : Color.clear)
        .focused($pencilFocused)
        .padding(.leading, 0.25 * Self.rem)
        .help(renamer.label)
        .accessibilityLabel(renamer.label)
    }

    private func field(_ renamer: ChatRenamer) -> some View {
        TextField(renamer.label, text: $text, selection: $selection)
            .focused($fieldFocused)
            .textFieldStyle(.plain)
            .font(Self.fieldFont)
            .foregroundStyle(Color.ghost.foreground)
            .fieldSurface(Color.ghost.background, tint: tint)
            .padding(.horizontal, 0.375 * Self.rem)
            .frame(height: 1.75 * Self.rem)
            .background(fill, in: box)
            .overlay(box.strokeBorder(Color.ghost.ring, lineWidth: Self.ringWidth))
            .padding(.leading, -0.375 * Self.rem)
            .onSubmit { finish(renamer, save: true, away: false) }
            // The field editor turns Escape into a cancel that onExitCommand never hears, so the key is read here.
            .onKeyPress(.escape) {
                finish(renamer, save: false, away: false)
                return .handled
            }
            .onChange(of: text) { _, new in if new.count > renamer.limit { text = String(new.prefix(renamer.limit)) } }
            .onChange(of: fieldFocused) { _, now in if !now && renaming { finish(renamer, save: true, away: true) } }
            .onAppear { fieldFocused = true }
            .task {
                // The selection is ignored until the field has taken focus, so it is set a beat later.
                try? await Task.sleep(for: .milliseconds(200))
                selection = TextSelection(range: text.startIndex..<text.endIndex)
            }
            .accessibilityLabel(renamer.label)
    }

    /// `away` says the focus left on its own, so it is not pulled back to the pencil. An empty or unchanged name closes without asking the server.
    private func finish(_ renamer: ChatRenamer, save: Bool, away: Bool) {
        guard renaming else { return }
        let name = OrganiseRules.clean(text)
        if !save || name.isEmpty || name == OrganiseRules.clean(title) { return close(away: away) }
        guard !saving else { return }
        saving = true
        Task {
            let problem = await renamer.save(text)
            saving = false
            if let problem { toast?(ChatToast(text: problem, problem: true)) } else { close(away: away) }
        }
    }

    private func close(away: Bool) {
        refocus = !away
        renaming = false
    }
}

#if os(macOS)
/// The Sub sessions button: the page's list-tree icon, with the count and what waits on the owner in its name, and a warning mark while something does. It shows for a group's
/// chat and for any chat with a session nested under it, and opens the panel on that tab or closes it, as the Terminal button does.
private struct SubsButton: View {
    @Environment(AppModel.self) private var app
    let chat: ChatContext
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        if let index = app.index, GroupRules.subsOffered(index, chat: chat.sessionID) {
            let cards = chat.store(GroupCards.self) { GroupCards(client: chat.client, refreshIndex: { [app] in await app.refreshIndex() }) }
            let needs = cards.needs(in: GroupRules.scope(index, chat: chat.sessionID))
            let status = GroupRules.subsStatus(index, chat: chat.sessionID, needs: needs)
            let name = GroupRules.subsButtonName(total: status.total, needs: status.needs)
            let shown = chat.shownTab
            Button { chat.panels.toggle(chat.sessionID, .subs, shown: shown) } label: { PageIcon(.listTree, size: Self.rem) }
                .buttonStyle(.ghost(.ghost, size: .icon))
                .background(shown == .subs ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
                .overlay(alignment: .topTrailing) {
                    if status.needs > 0 { ToolMark(color: Color.ghost.warning) }
                }
                .help(name)
                .accessibilityLabel(name)
                .accessibilityValue(shown == .subs ? "expanded" : "collapsed")
                // The pull requests of the sessions it counts, so the count is right with the panel closed.
                .task(id: GroupRules.scope(index, chat: chat.sessionID).map { "\($0.id)\(GroupRules.stamp($0))" }.joined(separator: ",")) {
                    await cards.refresh(index, chat: chat.sessionID, drawn: [])
                }
        }
    }
}
#endif

/// The page's dot on the corner of a tool.
private struct ToolMark: View {
    let color: Color
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        Circle().fill(color).frame(width: 0.5 * Self.rem, height: 0.5 * Self.rem)
            .background(Circle().fill(Color.ghost.background).padding(-2))
            .padding(0.3125 * Self.rem).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The Subagents button: the page's bot icon with the counts in its name and a green mark while one runs. On the Mac it shows once the chat has had a helper and opens the panel on
/// that tab or closes it, as the Sub sessions button does. On the phone it opens the cards in a sheet.
private struct AgentsButton: View {
    @Environment(ChatModel.self) private var model
    let chat: ChatContext
    #if os(iOS)
    @State private var open = false
    #endif
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let agents = model.agents
        #if os(macOS)
        if chat.agentsOffered {
            let shown = chat.shownTab
            Button { chat.panels.toggle(chat.sessionID, .agents, shown: shown) } label: { PageIcon(.bot, size: Self.rem) }
                .buttonStyle(.ghost(.ghost, size: .icon))
                .background(shown == .agents ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
                .overlay(alignment: .topTrailing) {
                    if !ChatAgents.parts(agents).running.isEmpty { ToolMark(color: Color.ghost.success) }
                }
                .help(ChatAgents.buttonName(agents))
                .accessibilityLabel(ChatAgents.buttonName(agents))
                .accessibilityValue(shown == .agents ? "expanded" : "collapsed")
        }
        #else
        if !agents.isEmpty {
            Button { open.toggle() } label: { PageIcon(.bot, size: Self.rem) }
                .buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
                .overlay(alignment: .topTrailing) {
                    if !ChatAgents.parts(agents).running.isEmpty { ToolMark(color: Color.ghost.success) }
                }
                .accessibilityLabel("Subagents, \(ChatAgents.summaryLine(agents))")
                .accessibilityValue(open ? "expanded" : "collapsed")
                .sheet(isPresented: $open) { AgentSheet() }
        }
        #endif
    }
}

#if os(iOS)
/// The page's list-tree button for the sessions under this chat, with an orange dot while any waits on the owner.
private struct PhoneSubsButton: View {
    @Environment(AppModel.self) private var app
    let sessionID: String
    let cards: GroupCards?
    let open: @MainActor () -> Void

    var body: some View {
        if let index = app.index {
            let needs = cards?.needs(in: GroupRules.scope(index, chat: sessionID)) ?? []
            let status = GroupRules.subsStatus(index, chat: sessionID, needs: needs)
            Button(action: open) { PageIcon(.listTree) }
                .buttonStyle(.ghost(.ghost, size: .icon, holdsLayout: true))
                .overlay(alignment: .topTrailing) {
                    if status.needs > 0 { ToolMark(color: Color.ghost.warning) }
                }
                .accessibilityLabel(GroupRules.subsButtonName(total: status.total, needs: status.needs))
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
