import GhostShellKit
import SwiftUI

/// The sidebar. It holds the sidebar's state, header and footer, and leaves the list to SidebarList. Later features plug in through SidebarSlots.
public struct SidebarScreen: View {
    @Environment(AppModel.self) private var model

    public init() {}

    public var body: some View {
        SidebarHost(defaults: model.defaults)
    }
}

private struct SidebarHost: View {
    @State private var state: SidebarState
    @State private var stackLimit: CGFloat = .infinity

    init(defaults: UserDefaults) { _state = State(initialValue: SidebarState(defaults: defaults)) }

    var body: some View {
        // The page's own top bar and footer replace the navigation bar, the search field and the toolbar. The title stays for the Back button of a chat.
        // One container, so the insets below hold one banner stack. On SidebarList itself they would land on its loading line and its list in turn,
        // and the swap would rebuild the stack and cancel its one-time passkey offer.
        ZStack { SidebarList().flatScrollEdges() }
            // The page draws the banners under the logo row (public/ui/sessions-list.js:1403).
            .safeAreaInset(edge: .top, spacing: 0) { BannerStack(limit: stackLimit) }
            #if os(iOS)
            // Read outside the stack's own inset, so the header, footer and system bars are the chrome and the stack is not.
            .onGeometryChange(for: CGFloat.self, of: { bannerStackLimit(screen: $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom, chrome: $0.safeAreaInsets.top + $0.safeAreaInsets.bottom) }) { stackLimit = $0 }
            #endif
            .safeAreaInset(edge: .top, spacing: 0) { SidebarHeader() }
            .safeAreaInset(edge: .bottom, spacing: 0) { SidebarFooter() }
            .background(Color.ghost.sidebar.ignoresSafeArea())
            .modifier(ProjectsRailHost())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            .overlay { if state.searchOpen { SearchDialog() } }
            #endif
            .modifier(SidebarWatchSlot())
            .modifier(OrganiseHost())
            .navigationTitle("Sessions")
            // Last, so the header, footer and watch slot all read the same state.
            .environment(state)
    }
}
