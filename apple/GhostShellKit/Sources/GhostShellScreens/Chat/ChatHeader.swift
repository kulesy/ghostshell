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
    @State private var asking = false
    @State private var failure: String?

    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let chat = model.chat
        HStack(alignment: .center, spacing: 0.75 * Self.rem) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title.isEmpty ? "Untitled" : title).font(.geist(Self.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                Text(verbatim: subtitle(chat)).font(.geistMono(0.75 * Self.rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0.5 * Self.rem) {
                if archivable { archiveButton(chat) }
                SubsButton(chat: chat)
                AgentsButton(chat: chat)
                TerminalToggle(chat: chat)
                ChatLamp(state: lampState(chat)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Self.rem).padding(.vertical, 0.65 * Self.rem)
        .frame(maxWidth: .infinity)
        .background(Color.ghost.background)
        .overlay(alignment: .bottom) { Hairline() }
        .confirmationDialog("Stop and archive \u{201C}\(title)\u{201D}?", isPresented: $asking) {
            Button("Stop and archive", role: .destructive) { archive(stop: true) }
        } message: { Text("It has a chat running, and archiving stops it.") }
        .alert("That did not work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(failure ?? "") }
    }

    private func archiveButton(_ chat: ChatContext) -> some View {
        Button { if chat.status?.running == true { asking = true } else { archive(stop: false) } } label: {
            Label(chat.status?.running == true ? "Stop and archive" : "Archive", systemImage: "archivebox").labelStyle(.iconOnly)
        }
        .buttonStyle(.ghost(.ghost, size: .icon))
        .help("Archive")
    }

    /// Without `stop` the server refuses a chat that is running, which turns into the question. The list's archive opens the next session.
    private func archive(stop: Bool) {
        let id = model.chat.sessionID
        Task {
            do {
                if let organise = app.organise {
                    // A session the list no longer holds is already gone.
                    if let row = app.index.flatMap({ OrganiseRules.find($0, id) }) { try await organise.archiveAndLand(row, stop: stop) }
                } else {
                    // Before the sidebar has made its model there is no landing to run, so the archive goes straight to the server.
                    try await app.client?.archiveSession(id, stop: stop)
                }
            } catch GhostShellError.running {
                asking = true
            } catch {
                failure = error.localizedDescription
            }
            await app.refreshIndex()
        }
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

/// The Subagents button: the page's bot icon with the counts in its name and a green mark while one runs. It shows once the chat has had a helper, and opens the panel on that
/// tab or closes it, as the Sub sessions button does.
private struct AgentsButton: View {
    @Environment(ChatModel.self) private var model
    let chat: ChatContext
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        if chat.agentsOffered {
            let agents = model.agents
            let name = ChatAgents.buttonName(agents)
            let shown = chat.shownTab
            Button { chat.panels.toggle(chat.sessionID, .agents, shown: shown) } label: { PageIcon(.bot, size: Self.rem) }
                .buttonStyle(.ghost(.ghost, size: .icon))
                .background(shown == .agents ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
                .overlay(alignment: .topTrailing) {
                    if !ChatAgents.parts(agents).running.isEmpty {
                        Circle().fill(Color.ghost.success).frame(width: 0.5 * Self.rem, height: 0.5 * Self.rem)
                            .background(Circle().fill(Color.ghost.background).padding(-2))
                            .padding(0.3125 * Self.rem).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .help(name)
                .accessibilityLabel(name)
                .accessibilityValue(shown == .agents ? "expanded" : "collapsed")
        }
    }
}
#endif
