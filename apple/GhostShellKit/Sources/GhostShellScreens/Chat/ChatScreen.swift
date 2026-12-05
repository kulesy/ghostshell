import GhostShellKit
import SwiftUI

/// A session's chat: the thread, the line that says what Claude is doing, and the layout the slots hang from.
struct ChatScreen: View {
    let sessionID: String
    /// A chat that is not a row in the list, such as a group's own, is named by the screen that holds it.
    var title: String?
    /// "Group" or "Section" for a group's own chat. A phone then draws the kind and the model under the title.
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
        // See https://github.com/kulesy/ghostshell/issues/148.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let groupKind, let model { ToolbarItem(placement: .principal) { GroupTitle(name: title, kind: groupKind, chat: model.chat) } }
        }
        #endif
        .task {
            guard let client = app.client else { return }
            let fresh = ChatModel(chat: ChatContext(sessionID: sessionID, client: client))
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
}

#if os(iOS)
/// A group chat's title as the page draws it: the name, then "Group session" and the model in muted mono.
private struct GroupTitle: View {
    let name: String
    let kind: String
    let chat: ChatContext

    var body: some View {
        let model = (chat.status?.shownModel ?? chat.status?.model).map { ComposerOptions.modelName($0) }
        VStack(spacing: 0) {
            Text(name).font(.geist(17, weight: .bold, relativeTo: .headline)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
            Text(["\(kind) session", model].compactMap { $0 }.joined(separator: " \u{00B7} ")).font(.geistMono(12, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif

private struct ChatLayout: View {
    let model: ChatModel
    let title: String
    let archivable: Bool
    @State private var height = EnvironmentValues().chatHeight
    @State private var toast: ChatToast?
    #if os(macOS)
    @State private var paneWidth: CGFloat = 1000
    /// The page's `PANEL`: the panel is 448 wide by default, at least 288, and leaves the thread 320. A pane narrower than 704 has no room for both.
    private static let sideFrom: CGFloat = 704
    private static func sideWidth(_ pane: CGFloat) -> CGFloat { min(448, max(288, pane - 320)) }
    #endif

    #if os(macOS)
    private static let toastCorner = Alignment.bottomTrailing
    private static let toastInset: CGFloat = 24
    #else
    private static let toastCorner = Alignment.bottom
    private static let toastInset: CGFloat = 16
    #endif

    private func thread(_ chat: ChatContext) -> some View {
        VStack(spacing: 0) {
            #if os(macOS)
            ChatHeader(title: title, archivable: archivable)
            #endif
            ChatThreadView()
            #if os(iOS)
            AgentStrip()
            #endif
            ChatSlots.prompts(chat)
            ChatNotices()
            ChatSlots.composer(chat)
        }
    }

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
        #if os(macOS)
        .toolbar { BareToolbarItems { ToolbarItemGroup { ChatSlots.fileToolbar(chat) } } }
        // The page's header is solid. A clear one lets scrolled messages run under the title.
        .toolbarBackground(Color.ghost.background, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        #else
        .toolbar { ToolbarItemGroup { ChatSlots.fileToolbar(chat); ChatSlots.terminalToolbar(chat) } }
        #endif
        #if os(iOS)
        // NOTE: [9 Nov 2026] EK - A phone has no room beside the thread, so the file panel and the terminal fill the screen and Back returns to the chat. They are not
        // navigationDestinations, because the split's compact column has no stack of its own, and a stack added there made Back pop the whole chat to the list.
        .overlay { if chat.terminalOpen { ChatSlots.terminal(chat).background(.background).accessibilityAddTraits(.isModal) } }
        .overlay { if chat.filePanelOpen { ChatSlots.filePanel(chat).background(.background).accessibilityAddTraits(.isModal) } }
        .overlay(alignment: .bottom) { ChatSlots.toast(chat) }
        // The page's file panel has its own strip with a close button and no session header, so the bar goes while a file is open.
        .toolbar(chat.filePanelOpen ? .hidden : .automatic, for: .navigationBar)
        .navigationBarBackButtonHidden(chat.filePanelOpen || chat.terminalOpen)
        .toolbar {
            if chat.terminalOpen {
                ToolbarItem(placement: .topBarLeading) {
                    Button { chat.terminalOpen = false } label: { HStack(spacing: 4) { Image(systemName: "chevron.left").fontWeight(.semibold); Text("Back") }.phoneIconTouch() }
                }
            }
        }
        // The composer under the terminal would keep the keyboard.
        .onChange(of: chat.terminalOpen) { _, open in if open { dismissKeyboard() } }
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
