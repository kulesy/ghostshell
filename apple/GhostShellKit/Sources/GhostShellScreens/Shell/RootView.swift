import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The whole window: sign-in until there is a token, then the sidebar beside the detail pane.
public struct RootView: View {
    @Bindable private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    /// The sidebar's state lives here so the Mac's search layer, which sits over the whole window, reads the same view and folds as the sidebar.
    @State private var sidebarState: SidebarState

    public init(model: AppModel) {
        self.model = model
        _sidebarState = State(initialValue: SidebarState(defaults: model.defaults))
    }

    public var body: some View {
        Group {
            switch model.phase {
            case .starting: Color.clear
            case .signedOut: SignInScreen()
            case .signedIn: split
            }
        }
        .environment(model)
        .environment(model.toasts)
        .onChange(of: model.visible) { _, visible in model.toasts.visible = visible }
        .environment(sidebarState)
        .task { await model.start() }
        // A fresh sidebar per sign-in, or the last chat's row stays chosen over an empty pane and a click on it does nothing.
        .onChange(of: model.phase) { _, phase in if phase == .signedOut { sidebarState = SidebarState(defaults: model.defaults) } }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            model.setVisible(phase == .active)
            if phase != .active { FileDrafts.flush() }
        }
        .modifier(ReconnectOnWake(model: model))
        #else
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeOcclusionStateNotification)) { _ in
            model.setVisible(NSApp.occlusionState.contains(.visible))
        }
        // The page takes a file dropped anywhere in the window, so the one target sits at the root. The box lights while it is over.
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { ComposerStore.shared.overWindow }, set: { ComposerStore.shared.overWindow = $0 })) { providers in
            guard ComposerStore.shared.onScreen != nil else { return false }
            // One attach for the whole drop, as the page does, so the limits count every file together.
            let group = DispatchGroup()
            let found = LockedURLs()
            for (n, provider) in providers.enumerated() {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { found.add(url, at: n) }
                    group.leave()
                }
            }
            group.notify(queue: .main) { Task { @MainActor in _ = ComposerStore.shared.drop(found.all) } }
            return true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in FileDrafts.flush() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in FileDrafts.flush() }
        #endif
    }

    // On a phone the split collapses to a stack. `preferredCompactColumn` is what the navigator drives, and it is ignored where both columns fit.
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var windowWidth: CGFloat = 960
    #if DEBUG && os(macOS)
    /// The test run narrows the sidebar this way, because its screen is too small for a window wide enough to show the side terminal.
    @State private var debugSidebar: CGFloat?
    #endif

    private var split: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            SidebarScreen()
                .environment(\.narrowWindow, windowWidth < 768)
                #if os(macOS)
                .toolbar(removing: .sidebarToggle)
                #endif
                // NOTE: [18 Nov 2026] EK - on macOS 27.0 a toolbar modifier after this one drops the width, and the column falls to about 145pt.
                .navigationSplitViewColumnWidth(sidebarWidth)
        } detail: {
            detailPane
                .environment(\.narrowWindow, windowWidth < 768)
        }
        .overlay(alignment: ToastRegion.corner) { if !searchDrawsNote { ToastRegion(room: windowWidth - sidebarWidth) } }
        #if os(macOS)
        .toolbar(removing: .sidebarToggle)
        #endif
        #if os(iOS)
        .modifier(OrganiseQuestion(organise: model.organise))
        #else
        .background { windowLayer }
        // NOTE: [25 Nov 2026] EK - A title bar with no items is 20pt shorter, so a chat would jump each time a file or a page put one there.
        .toolbar {
            if model.navigator.selectedSessionID != nil {
                BareToolbarItems { ToolbarItem { Color.clear.frame(width: 16, height: 16).accessibilityHidden(true) } }
            }
        }
        #endif
        .modifier(CompactColumnFollowsNavigator(column: $compactColumn))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0; model.rail.fit(width: $0) }
        #if DEBUG && os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("GSDebugSidebar"))) { note in
            debugSidebar = (note.object as? String).flatMap(Double.init).map { CGFloat($0) }
        }
        #endif
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("GSDebugDrag"))) { note in
            model.organise?.debugDrag(note.object as? String ?? "")
        }
        #endif
    }

    /// The Mac's search layer covers the note's place, so it draws the note itself.
    private var searchDrawsNote: Bool {
        #if os(macOS)
        model.navigator.searching
        #else
        false
        #endif
    }

    #if os(macOS)
    /// The viewer, the force-restart question and search cover the whole window, so they are laid over it from AppKit with what the old pane overlay inherited.
    private var windowLayer: some View {
        let layer = model.navigator.overlay.map { AnyView($0.environment(model).environment(model.toasts).environment(sidebarState).environment(\.narrowWindow, windowWidth < 768)) }
        let navigator = model.navigator
        return WindowLayerInstaller(layer: layer, blur: navigator.overlayBlur) { navigator.overlayKeys?($0) ?? false }
    }
    #endif

    @ViewBuilder private var detailPane: some View {
        let pane = Group { if let detail = model.navigator.detail { detail } else { EmptyDetail() } }
        #if os(macOS)
        // NOTE: [18 Nov 2026] EK - A chat pane asks for more than 640pt less the sidebar, and the split then runs wider than the window and off both its edges.
        NoMinimumWidth { pane }
            // The page's sheet overlay, 50% black. The sheet is in the sidebar column, so this covers the pane beside it and its title bar.
            .overlay {
                if model.rail.sheet && !model.rail.wide {
                    let close = { model.organise?.saveRailName(); model.rail.closeSheet() }
                    Color.black.opacity(0.5).contentShape(Rectangle()).onTapGesture { close() }.accessibilityHidden(true)
                        .background(TitleBarScrim(color: NSColor.black.withAlphaComponent(0.5), onClick: close))
                }
            }
        #else
        pane
        #endif
    }

    /// The page's `--list-width`, 25.5rem, from 56rem up. Narrower, the page's drawer is 18rem, which the Mac keeps beside the detail pane.
    /// A docked rail adds its own 14rem, and the sheet takes the column over for as long as it is open.
    private var sidebarWidth: CGFloat {
        #if os(macOS)
        let rem = GhostMetrics.current.rem
        if model.rail.sheet && !model.rail.wide { return ProjectsRail.sheetWidth(window: windowWidth, rem: rem) }
        let dock = model.rail.wide && model.rail.docked ? ProjectsRail.dockWidth(rem: rem) : 0
        #if DEBUG
        if let debugSidebar { return debugSidebar + dock }
        #endif
        return (ProjectsRail.isWide(windowWidth) ? 382 : 270) + dock
        #else
        260
        #endif
    }
}

#if os(macOS)
/// Fills what it is offered and reports no minimum width, so a pane inside it can be squeezed without widening the split that holds it.
private struct NoMinimumWidth<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View { NoMinimumLayout { content } }
}

private struct NoMinimumLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: proposal.width ?? ideal.width, height: proposal.height ?? ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}
#endif

/// The page's empty pane: the mark floating over a soft shadow, and a line with the shortcuts as key caps.
struct EmptyDetail: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now
    /// What the page's `rem` sizes come to, as read at 16pt.
    private let k = GhostMetrics.current.scale

    var body: some View {
        VStack(spacing: 24 * k) {
            if reduceMotion || LiveMotion.still { emblem(.emblem) } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { emblem(.emblem(at: $0.date.timeIntervalSince(start))) }
            }
            FlowLayout(spacing: 4 * k, alignment: .center, lineSpacing: 0) {
                words("Pick a session, press"); key("\u{2318}F"); words("to find one,"); key("\u{2318}N"); words("to start a new one, or")
                key("\u{21E7}\u{2318}N"); words("to start one in Home.")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pick a session, press Command F to find one, Command N to start a new one, or Shift Command N to start one in Home.")
            // The paragraph's bottom margin, which lifts the pair above the middle on the page.
            .padding(.bottom, 16 * k)
        }
        .padding(32 * k)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ghost.background)
    }

    private func emblem(_ pose: ShellPose) -> some View {
        ShellMark(pose: pose).frame(width: 88 * k, height: 88 * k).foregroundStyle(Color.ghost.foreground)
            .offset(y: -4 * k * pose.lift)
            .frame(width: 88 * k, height: 108 * k, alignment: .top)
            .overlay(alignment: .bottom) {
                Rectangle().fill(EllipticalGradient(colors: [Color.ghost.emblemShadow, Color.ghost.emblemShadow.opacity(0)]))
                    .frame(width: 56 * k, height: 8 * k)
                    .scaleEffect(1 - 0.12 * pose.lift).opacity(1 - 0.4 * pose.lift)
            }
            .accessibilityHidden(true)
    }

    /// One text per word, so the line wraps between any two words as the page's paragraph does.
    private func words(_ text: String) -> some View {
        ForEach(text.split(separator: " ").map(String.init), id: \.self) { word in
            Text(word).font(.geist(16 * k, relativeTo: .body)).foregroundStyle(Color.ghost.mutedForeground).fixedSize().frame(minHeight: 24 * k)
                // SwiftUI's line box sets the letters lower than the page's, which leaves them below the chips.
                .offset(y: -1.5 * k)
        }
    }

    private func key(_ text: String) -> some View { KeyChip(text).frame(minHeight: 24 * k) }
}

/// The page's `kbd`: a muted chip, 1.25rem tall, in 0.75rem medium.
struct KeyChip: View {
    let text: String
    private let k = GhostMetrics.current.scale

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.geist(12 * k, weight: .medium, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
            .padding(.horizontal, 4 * k).frame(minWidth: 20 * k, minHeight: 20 * k).fixedSize()
            .background(Color.ghost.muted, in: GhostCorner(GhostMetrics.current.sm))
    }
}

#if os(macOS)
/// Items without the toolbar's shared glass capsule, which shows as an empty pill while an item has nothing to draw.
struct BareToolbarItems<Content: ToolbarContent>: ToolbarContent {
    @ToolbarContentBuilder let content: Content

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) { content.sharedBackgroundVisibility(.hidden) } else { content }
    }
}
#endif

#if os(macOS)
/// The files of a drop arrive one provider at a time on other threads.
private final class LockedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [Int: URL] = [:]
    func add(_ url: URL, at n: Int) { lock.withLock { urls[n] = url } }
    var all: [URL] { lock.withLock { urls.sorted { $0.key < $1.key }.map(\.value) } }
}
#endif
