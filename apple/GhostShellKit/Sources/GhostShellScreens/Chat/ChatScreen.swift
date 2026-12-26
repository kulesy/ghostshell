import GhostShellKit
import SwiftUI

/// A session's chat: the thread, the line that says what Claude is doing, and the layout the slots hang from.
struct ChatScreen: View {
    let sessionID: String
    /// A chat that is not a row in the list, such as a group's own, is named by the screen that holds it.
    var title: String?
    /// "Group" or "Section" for a group's own chat. A phone then says so under the title.
    var groupKind: String?

    var body: some View { ChatHost(sessionID: sessionID, named: title, groupKind: groupKind).id(sessionID) }
}

private struct ChatHost: View {
    @Environment(AppModel.self) private var app
    let sessionID: String
    var named: String?
    var groupKind: String?
    @State private var model: ChatModel?

    var body: some View {
        let title = named ?? app.rows.first { $0.id == sessionID }?.title ?? ""
        Group {
            if let model { ChatLayout(model: model, title: title, archivable: groupKind == nil && named == nil).environment(model) } else { Color.clear }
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
            let fresh = ChatModel(chat: context)
            model = fresh
            await fresh.run(reconnects: app.reconnects)
            fresh.close()
        }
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
    let model: ChatModel
    let title: String
    let archivable: Bool
    @State private var height = EnvironmentValues().chatHeight
    @State private var headerHeight: CGFloat = 0
    @State private var toast: ChatToast?
    @State private var windowHeight = EnvironmentValues().windowHeight
    @State private var threadHeight = EnvironmentValues().threadHeight
    #if os(macOS)
    @State private var paneWidth: CGFloat = 1000
    @State private var stackHeight: CGFloat = 0
    /// Typing brings a prompt box below the fold into view, as a browser scrolls to the caret. It drops back once the draft is sent or cleared.
    @State private var showsFoot = false
    /// The page's `PANEL`: the panel is 448 wide by default, at least 288, and leaves the thread 320. A pane narrower than 704 has no room for both.
    private static let sideFrom: CGFloat = 704
    private static func sideWidth(_ pane: CGFloat) -> CGFloat { min(448, max(288, pane - 320)) }
    #else
    @Environment(AppModel.self) private var app
    @Environment(\.groupSubs) private var groupSubs
    @State private var showSubs = false
    @State private var cards: GroupCards?
    #endif

    #if os(macOS)
    private static let toastCorner = Alignment.bottomTrailing
    private static let toastInset: CGFloat = 24
    #else
    private static let toastCorner = Alignment.bottom
    private static let toastInset: CGFloat = 16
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
            ChatThreadView()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { threadHeight = $0 }
            // The dock starts under the header, so a taller cap would put a card's buttons past the window's edge.
            ChatSlots.prompts(chat).environment(\.chatHeight, height - headerHeight)
            ChatNotices()
            ChatSlots.composer(chat)
        }
        .environment(\.threadHeight, threadHeight)
    }

    private func header(_ chat: ChatContext) -> some View {
        #if os(macOS)
        ChatHeader(title: title, archivable: archivable)
        #else
        ChatHeader(title: title, archivable: archivable, cards: groupSubs?.cards ?? cards, openSubs: openSubs, covered: chat.terminalOpen || chat.filePanelOpen || showSubs)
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
    /// As the page does (public/ui/terminal-rules.js): the terminal sits beside the thread in a pane 704pt wide or more, and covers it in a narrower one.
    private func column(_ chat: ChatContext) -> some View {
        HStack(spacing: 0) {
            thread(chat)
            if paneWidth >= Self.sideFrom && chat.terminalOpen {
                ChatSlots.terminal(chat).frame(width: Self.sideWidth(paneWidth)).background(Color.ghost.background)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.ghost.border).frame(width: 1) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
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
        .toolbar { BareToolbarItems { ToolbarItemGroup { ChatSlots.fileToolbar(chat) } } }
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
        .overlay(alignment: .bottom) { ChatSlots.toast(chat) }
        .navigationBarBackButtonHidden(chat.filePanelOpen || chat.terminalOpen || showSubs)
        // The composer under a panel would keep the keyboard.
        .onChange(of: chat.terminalOpen) { _, open in if open { dismissKeyboard() } }
        .onChange(of: showSubs) { _, open in if open { dismissKeyboard() } }
        .onAppear { if cards == nil { cards = GroupCards.of(app) } }
        #else
        .overlay {
            if chat.terminalOpen && paneWidth < Self.sideFrom {
                ChatSlots.terminal(chat).background(Color.ghost.background).accessibilityAddTraits(.isModal)
            }
        }
        // The page's file panel takes the whole main pane. An inspector squeezed the chat to a sliver and ran past the window's edge.
        .overlay { if chat.filePanelOpen { ChatSlots.filePanel(chat).background(.background).accessibilityAddTraits(.isModal) } }
        #endif
        .overlay { ChatSlots.viewer(chat) }
        .environment(\.chatToast) { toast = $0 }
        .overlay(alignment: Self.toastCorner) {
            if let toast { ChatToastCard(toast: toast).padding(Self.toastInset).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.easeOut(duration: 0.2), value: toast)
        .task(id: toast?.id) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            toast = nil
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let link = ChatLink(url: url) else { return .discarded }
            return ChatSlots.openLink(link, chat) ? .handled : .discarded
        })
        .task { await model.keepDay() }
    }
}
