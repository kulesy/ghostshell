import GhostShellKit
import SwiftUI

/// The sidebar. It holds the sidebar's header and footer, and leaves the list to SidebarList. Later features plug in through SidebarSlots.
public struct SidebarScreen: View {
    public init() {}

    public var body: some View {
        SidebarHost()
    }
}

private struct SidebarHost: View {
    #if os(iOS)
    @Environment(AppModel.self) private var model
    #endif
    @State private var stackLimit: CGFloat = .infinity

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
            // A phone's dialog fills the sidebar's screen. The Mac's is a layer over the whole window, which RootView hosts.
            .overlay { if model.navigator.searching { SearchDialog() } }
            #endif
            .modifier(SidebarWatchSlot())
            .modifier(OrganiseHost())
            .navigationTitle("Sessions")
    }
}
