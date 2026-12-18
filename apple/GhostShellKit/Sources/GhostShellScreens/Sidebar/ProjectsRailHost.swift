import GhostShellKit
import SwiftUI

/// Draws the projects rail around the sidebar. On the Mac a docked rail is a column beside the list, and the sheet fills the column over it.
/// A phone draws the sheet over the sidebar with a scrim, as it always has.
struct ProjectsRailHost: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    private let metrics = GhostMetrics.current

    func body(content: Content) -> some View {
        let rail = app.rail
        #if os(macOS)
        // The list stays in one place in the tree whatever the rail does, so opening it never rebuilds the list or the banners.
        // The sheet is drawn in the column because the AppKit list paints over anything laid above it. RootView widens the column and draws the scrim.
        let sheet = rail.sheet && !rail.wide
        ZStack {
            HStack(spacing: 0) {
                if rail.wide && rail.docked {
                    ProjectsPanel(docked: true)
                        .frame(width: ProjectsRail.dockWidth(rem: metrics.rem))
                        .overlay(alignment: .trailing) { Rectangle().fill(Color.ghost.sidebarBorder).frame(width: 1) }
                }
                content
                    .opacity(sheet ? 0 : 1)
                    .allowsHitTesting(!sheet)
                    .accessibilityHidden(sheet)
            }
            if sheet { ProjectsPanel(docked: false) }
        }
        .onChange(of: state.project) { rail.closeSheet() }
        #else
        content
            .overlay {
                GeometryReader { proxy in
                    if rail.sheet {
                        ZStack(alignment: .leading) {
                            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { rail.closeSheet() }.accessibilityHidden(true)
                            ProjectsPanel(docked: false)
                                .frame(width: ProjectsRail.sheetWidth(window: proxy.size.width, rem: metrics.rem))
                                .transition(.move(edge: .leading))
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: rail.sheet)
            .onChange(of: state.project) { rail.closeSheet() }
        #endif
    }
}
