#if os(macOS)
import GhostShellKit
import SwiftUI

/// The page's chat head, fixed above the thread: the name, a line of mono under it, and the tools and the lamp on the right.
struct ChatHeader: View {
    @Environment(AppModel.self) private var app
    @Environment(ChatModel.self) private var model
    let title: String
    /// A group's own chat is not a row, so it has nothing to archive.
    let archivable: Bool
    @State private var found: Bool?
    /// The header's own press waits for its note, so a failure from it shows here and not one from the sidebar.
    @State private var pressed = false
    @State private var failure: OrganiseModel.Note?

    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let chat = model.chat
        // A chat the list does not hold, such as an archived one, takes its name from its own session.
        let shown = title.isEmpty ? chat.session.title : title
        HStack(alignment: .center, spacing: 0.75 * Self.rem) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: shown.isEmpty ? "Untitled" : shown).font(.geist(Self.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                Text(verbatim: subtitle(chat)).font(.geistMono(0.75 * Self.rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0.5 * Self.rem) {
                if archivable { archiveButton(chat, named: shown) }
                SubsButton(chat: chat)
                AgentsButton()
                // A group's own chat never gets a terminal, and one opened as a plain session says so once it loads.
                TerminalToggle(chat: chat, holdsPlace: archivable && model.phase != .loaded)
                ChatLamp(state: lampState(chat)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Self.rem).padding(.vertical, 0.65 * Self.rem)
        .frame(maxWidth: .infinity)
        .background(Color.ghost.background)
        .overlay(alignment: .bottom) { Hairline() }
        .task(id: archivable && unlisted) { await lookUpArchived(archivable && unlisted) }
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
            .buttonStyle(.ghost(.ghost, size: .icon))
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
        return [session.cwd.isEmpty ? nil : SidebarOutline.folderName(session.cwd), session.branch.isEmpty ? nil : session.branch,
                session.routine.map { "\($0) routine" }, settings.isEmpty ? nil : settings]
            .compactMap { $0 }.joined(separator: "  ")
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
                    if status.needs > 0 {
                        Circle().fill(Color.ghost.warning).frame(width: 0.5 * Self.rem, height: 0.5 * Self.rem)
                            .background(Circle().fill(Color.ghost.background).padding(-2))
                            .padding(0.3125 * Self.rem).allowsHitTesting(false).accessibilityHidden(true)
                    }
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
            .buttonStyle(.ghost(.ghost, size: .icon))
            .overlay(alignment: .topTrailing) {
                if !ChatAgents.parts(agents).running.isEmpty {
                    Circle().fill(Color.ghost.success).frame(width: 0.5 * Self.rem, height: 0.5 * Self.rem)
                        .background(Circle().fill(Color.ghost.background).padding(-2))
                        .padding(0.3125 * Self.rem).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .help("Subagents, \(summary)")
            .accessibilityLabel("Subagents, \(summary)")
            .accessibilityValue(open ? "expanded" : "collapsed")
            .popover(isPresented: $open, arrowEdge: .bottom) { AgentList(agents: agents).padding(12).frame(minWidth: 320) }
        }
    }
}
#endif
