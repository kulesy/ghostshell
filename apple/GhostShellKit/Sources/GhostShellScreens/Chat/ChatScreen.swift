import GhostShellKit
import SwiftUI

/// A session's chat: the thread, the line that says what Claude is doing, and the layout the slots hang from.
struct ChatScreen: View {
    let sessionID: String
    /// A chat that is not a row in the list, such as a group's own, is named by the screen that holds it.
    var title: String?
    /// "Group" or "Section" for a group's own chat. A phone then says so under the title.
    var groupKind: String?
    /// The group whose own chat this is, which the head renames by.
    var groupID: String?

    var body: some View { ChatHost(sessionID: sessionID, named: title, groupKind: groupKind, groupID: groupID).id(sessionID) }
}

/// How the chat's head renames the chat: the page's label and limit, and a save that returns the server's words when it refuses.
struct ChatRenamer {
    let label: String
    let limit: Int
    let save: @MainActor (String) async -> String?
}

private struct ChatHost: View {
    @Environment(AppModel.self) private var app
    let sessionID: String
    var named: String?
    var groupKind: String?
    var groupID: String?
    @State private var model: ChatModel?

    var body: some View {
        let title = named ?? app.rows.first { $0.id == sessionID }?.title ?? ""
        // The list's row first, so the panel does not wait for the chat to load, and it hears when the computer's cards come and go.
        let remote = app.rows.first { $0.id == sessionID }?.remote ?? model?.chat.session.remote
        Group {
            if let model { ChatLayout(model: model, title: title, archivable: groupKind == nil && named == nil, kind: groupKind, renamer: renamer, remote: remote).environment(model) } else { Color.clear }
        }
        .navigationTitle(title.isEmpty ? "Untitled" : title)
        #if os(macOS)
        // The chat's own header carries the title.
        .toolbar(removing: .title)
        #else
        // A large title collapses as the thread scrolls, which resizes the thread and moves it again, so a chat on iOS 26 never settles.
        // See https://github.com/kulesy/ghostshell/issues/148. The chat's own header hides the bar.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            guard let client = app.client else { return }
            let context = ChatContext(sessionID: sessionID, client: client)
            context.groupKind = groupKind
            context.toasts = app.toasts
            #if os(macOS)
            context.panels = app.panels
            #endif
            let fresh = ChatModel(chat: context)
            model = fresh
            await fresh.run(reconnects: app.reconnects)
            fresh.close()
        }
    }
}

extension ChatHost {
    /// What the head renames this chat with, as the page's `renamerFor`: a session by its id, a group by the group's, and a built-in section not at all.
    private var renamer: ChatRenamer? {
        #if os(macOS)
        if let groupKind {
            guard groupKind == "Group", let groupID, app.index?.features?.groupRename == true else { return nil }
            return ChatRenamer(label: "Rename group", limit: OrganiseRules.nameMax) { text in await write { try await $0.renameGroup(groupID, name: OrganiseRules.clean(text)) } }
        }
        guard named == nil else { return nil }
        let id = sessionID
        return ChatRenamer(label: "Rename session", limit: OrganiseRules.titleMax) { text in await write { try await $0.renameSession(id, title: OrganiseRules.clean(text)) } }
        #else
        return nil
        #endif
    }

    /// Runs the write, reads the list again so the new name shows, and returns the server's words when it refused.
    private func write(_ work: (GhostShellClient) async throws -> Void) async -> String? {
        guard let client = app.client else { return GhostShellError.signedOut.localizedDescription }
        var failure: String?
        do { try await work(client) } catch { failure = error.localizedDescription }
        await app.refreshIndex()
        return failure
    }
}

extension EnvironmentValues {
    /// The height of the chat's column, set by the chat screen. It is measured from the column and not from the prompt stack, because a stack that measured its own
    /// surroundings could change what it measured and never settle.
    @Entry var chatHeight: CGFloat = 560
    /// The height of the window, which the page's `45dvh` follows. The chat screen measures it as its column plus the safe areas around it.
    @Entry var windowHeight: CGFloat = 800
    /// The height of the thread above the prompt dock. The thread takes what the dock leaves, so thread plus dock is the room the dock can have, and a stack that measures it never feeds back.
    @Entry var threadHeight: CGFloat = 400
    /// The prompt box calls this when its draft changes, with whether any text is left.
    @Entry var draftTyped: (@MainActor @Sendable (Bool) -> Void)? = nil
}

#if os(iOS)
/// What a group's screen hands its chat: what the Sub sessions panel remembers, and how to open it over the chat.
struct GroupSubs {
    var cards: GroupCards?
    /// Nil while the panel is beside the chat.
    var open: (@MainActor @Sendable () -> Void)?
}

extension EnvironmentValues {
    @Entry var groupSubs: GroupSubs? = nil
}
#endif

private struct ChatLayout: View {
    @Environment(ToastCenter.self) private var toasts
    let model: ChatModel
    let title: String
    let archivable: Bool
    var kind: String?
    var renamer: ChatRenamer?
    /// The linked computer the session runs on. Its chat has no thread and no message box.
    var remote: RemoteHost?
    @State private var height = EnvironmentValues().chatHeight
    @State private var headerHeight: CGFloat = 0
    @State private var windowHeight = EnvironmentValues().windowHeight
    @State private var threadHeight = EnvironmentValues().threadHeight
    #if os(macOS)
    @Environment(AppModel.self) private var app
    @State private var paneWidth: CGFloat = 1000
    @State private var stackHeight: CGFloat = 0
    /// Typing brings a prompt box below the fold into view, as a browser scrolls to the caret. It drops back once the draft is sent or cleared.
    @State private var showsFoot = false
    @State private var measured = false
    private var over: Bool { PanelRules.mode(Double(paneWidth)) == .over }

    /// What the panel's automatic opening depends on, so it is worked out again only when one of them moves.
    private struct Settle: Equatable {
        var offered: Bool
        var side: Bool
        var measured: Bool
    }
    #else
    @Environment(AppModel.self) private var app
    @Environment(\.groupSubs) private var groupSubs
    @State private var showSubs = false
    @State private var cards: GroupCards?
    #endif

    private func thread(_ chat: ChatContext) -> some View {
        #if os(macOS)
        // A question card keeps its height and the prompt box drops below the fold, as on the page. The stack then needs more than the window offers, so it hangs from the top
        // of a space that always takes the window's height. Left alone, its parent would centre it, and the header would go.
        Color.clear.overlay(alignment: .top) {
            stack(chat)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stackHeight = $0 }
                .offset(y: showsFoot ? min(0, height - stackHeight) : 0)
                .environment(\.draftTyped) { showsFoot = $0 }
        }
        .clipped()
        #else
        stack(chat)
        #endif
    }

    private func stack(_ chat: ChatContext) -> some View {
        VStack(spacing: 0) {
            header(chat)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            VStack(spacing: 0) {
                if let remote {
                    ElsewhereView(remote: remote, chat: chat)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { threadHeight = $0 }
                } else {
                    ChatThreadView()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { threadHeight = $0 }
                }
                // The dock starts under the header, so a taller cap would put a card's buttons past the window's edge.
                ChatSlots.prompts(chat).environment(\.chatHeight, height - headerHeight)
                ChatNotices()
                if remote == nil { ChatSlots.composer(chat) } else { ElsewhereNotice(chat: chat) }
            }
            #if os(iOS)
            // Starts under the header, so the slash list stops at it.
            .coordinateSpace(.named(ComposerView.screen))
            #endif
        }
        .environment(\.threadHeight, threadHeight)
    }

    private func header(_ chat: ChatContext) -> some View {
        #if os(macOS)
        ChatHeader(title: title, archivable: archivable, kind: kind, renamer: renamer, remote: remote)
        #else
        ChatHeader(title: title, archivable: archivable, kind: kind, remote: remote, cards: groupSubs?.cards ?? cards, openSubs: openSubs, covered: chat.terminalOpen || chat.filePanelOpen || showSubs)
            // The last session under the chat can be archived from the panel, which then has nothing to show.
            .onChange(of: subs == nil) { _, gone in if gone { showSubs = false } }
        #endif
    }

    #if os(iOS)
    /// The sessions under a chat that no group screen holds, for the panel over it.
    private var subs: GroupTarget? {
        guard let index = app.index, index.features?.subStatus == true else { return nil }
        return GroupRules.groupOfChat(index, model.chat.sessionID) ?? GroupRules.below(index, model.chat.sessionID)
    }

    /// A group's screen says how its panel opens. Any other chat opens its own, when it has sessions under it.
    private var openSubs: (@MainActor @Sendable () -> Void)? {
        if let groupSubs { return app.index?.features?.subStatus == true ? groupSubs.open : nil }
        if subs == nil { return nil }
        return { showSubs = true }
    }
    #endif

    #if os(macOS)
    /// As the page does (public/ui/panel.js): the panel sits beside the header and the thread in a pane 704pt wide or more, and covers them in a narrower one.
    private func column(_ chat: ChatContext) -> some View {
        // A panel kept open waits for the pane's real width, so it never draws beside the chat in a narrow window first.
        // A session on a linked computer has nothing for the panel.
        let tab = remote == nil ? chat.shownTab : nil
        let open = measured && tab != nil
        let width = PanelRules.clamp(chat.panels.width, paneWidth)
        // A chat under the panel takes no keys, as the page makes it inert.
        return thread(chat).disabled(over && tab != nil)
        .padding(.trailing, open && !over ? width : 0)
        // One panel for both places, so a window resized past the break keeps the panel's drafts, scroll and open cards.
        .overlay(alignment: .trailing) {
            if open {
                SidePanel(chat: chat, over: over, paneWidth: paneWidth).frame(width: over ? nil : width).accessibilityAddTraits(over ? .isModal : [])
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0; measured = true }
        // Set apart from the panel's own rules below, so a first subagent does not put a tab the owner chose back to Sub sessions.
        .onChange(of: ChatAgents.tabOffered(app.index?.features, model.agents), initial: true) { _, now in chat.agentsOffered = now }
        // A panel the owner has not chosen opens on Sub sessions when the chat has some and there is room, and goes when there is not.
        .onChange(of: Settle(offered: GroupRules.subsOffered(app.index, chat: chat.sessionID), side: !over, measured: measured), initial: true) { _, now in
            chat.subsOffered = now.offered
            chat.panelOver = !now.side
            guard now.measured, remote == nil else { return }
            if PanelRules.opensByDefault(saved: chat.panels.isSaved(chat.sessionID), offered: now.offered, mode: now.side ? .side : .over) {
                chat.panels.openQuietly(chat.sessionID, .subs)
            } else if !now.offered || !now.side {
                chat.panels.closeQuietly(chat.sessionID)
            }
        }
        // Ctrl+` shows the terminal, switches to it or closes the panel, as the Terminal button does.
        .background {
            Button("Terminal") { chat.panels.toggle(chat.sessionID, .terminal, shown: chat.shownTab) }
                .keyboardShortcut("`", modifiers: .control).disabled(!chat.terminalAvailable)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    #endif

    @ViewBuilder private func content(_ chat: ChatContext) -> some View {
        #if os(macOS)
        column(chat)
        #else
        thread(chat)
        #endif
    }

    var body: some View {
        @Bindable var chat = model.chat
        content(chat)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .environment(\.chatHeight, height)
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { windowHeight = $0 }
        .environment(\.windowHeight, windowHeight)
        #if os(macOS)
        // The page's header is solid. A clear one lets scrolled messages run under the title.
        .toolbarBackground(Color.ghost.background, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        #endif
        #if os(iOS)
        // NOTE: [9 Nov 2026] EK - A phone has no room beside the thread, so the file panel and the terminal fill the screen and their close buttons return to the chat. They are not
        // navigationDestinations, because the split's compact column has no stack of its own, and a stack added there made Back pop the whole chat to the list.
        // Each draws the page's own panel head over the chat's header, and the header turns the swipe back off while one is open.
        .overlay {
            if chat.terminalOpen {
                ChatSlots.terminal(chat).background(.background).accessibilityAddTraits(.isModal)
            }
        }
        .overlay {
            if chat.filePanelOpen {
                ChatSlots.filePanel(chat).background(.background).accessibilityAddTraits(.isModal)
            }
        }
        .overlay {
            if showSubs, let cards, let target = subs {
                VStack(spacing: 0) {
                    SubSessionsHeader { showSubs = false }
                    Divider()
                    SubSessionsPanel(target: target, chat: chat.sessionID, cards: cards)
                }
                .background(.background).accessibilityAddTraits(.isModal)
            }
        }
        .navigationBarBackButtonHidden(chat.filePanelOpen || chat.terminalOpen || showSubs)
        // The composer under a panel would keep the keyboard.
        .onChange(of: chat.terminalOpen) { _, open in if open { dismissKeyboard() } }
        .onChange(of: showSubs) { _, open in if open { dismissKeyboard() } }
        .onAppear { if cards == nil { cards = GroupCards.of(app) } }
        #endif
        .overlay { ChatSlots.viewer(chat) }
        .environment(\.chatToast) { toasts.say($0.text, problem: $0.problem, lasts: 2) }
        .environment(\.openURL, OpenURLAction { url in
            guard let link = ChatLink(url: url) else { return .discarded }
            return ChatSlots.openLink(link, chat) ? .handled : .discarded
        })
        .task { await model.keepDay() }
    }
}
