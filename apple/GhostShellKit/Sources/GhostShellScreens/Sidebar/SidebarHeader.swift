import GhostShellKit
import SwiftUI

/// Above the list, as the page draws it: the top bar and the server's warning when it has one.
struct SidebarHeader: View {
    @Environment(AppModel.self) private var model
    private let metrics = GhostMetrics.current
    private static let face = GhostFace.sans(14, relativeTo: .footnote)

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar()
            ChipsTab()
            if let problem = model.index?.problem {
                // The page's .problem: 14px text on a 1.5 line, 0.6rem by 0.75rem inside, 0.5rem out at the sides and below.
                Text("\(problem).")
                    .font(Self.face.font)
                    #if os(iOS)
                    .cssLine(Self.face, 21)
                    #else
                    .lineSpacing(0.16 * 14)
                    #endif
                    .foregroundStyle(Color.ghost.warningForeground)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 0.75 * metrics.rem)
                    .padding(.vertical, 0.6 * metrics.rem)
                    .background(Color.ghost.warningMuted, in: GhostShape(GhostRadius.lg))
                    .padding(.horizontal, 0.5 * metrics.rem)
                    .padding(.bottom, 0.5 * metrics.rem)
            }
        }
        .background(Color.ghost.sidebar)
        #if os(iOS)
        .overlay(alignment: .top) { MoveStrip() }
        #else
        // The page shows the strip only while the rail is shut. With the rail open its rows take a group's drop.
        .overlay(alignment: .top) { if !model.rail.open { MacMoveStrip() } }
        #endif
    }
}

/// The page's top bar: the projects button, the wordmark, then New and search.
struct SidebarTopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise: OrganiseModel?
    #if os(macOS)
    @FocusState private var toggleFocused: Bool
    #endif
    private let k = GhostMetrics.current.rem / 16
    // The page's `.list-head` pads 0.5rem with a 0.5rem gap, and `.brand` puts 0.375rem after the mark. The iPhone's 44pt buttons
    // reach 6pt past the page's on each side, so 2pt at each end puts their icons where the page's are.
    private let markGap = 0.375 * GhostMetrics.current.rem
    #if os(macOS)
    private let leading = 0.5 * GhostMetrics.current.rem
    private let brandInset = 0.5 * GhostMetrics.current.rem
    private let trailing: CGFloat = 4
    #else
    private let leading: CGFloat = 2
    private let brandInset: CGFloat = 2
    private let trailing: CGFloat = 2
    #endif

    private func projectsIcon(_ others: ViewLamp?) -> some View {
        PageIcon(.panelLeft).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            .overlay(alignment: .topTrailing) {
                // The 44pt square reaches 6pt past the page's 32px button on each side.
                if let others { toggleDot(others).padding(6) }
            }
    }

    /// The page's toggle: it opens and closes the rail, a left sheet on a phone and a column or sheet on the Mac.
    @ViewBuilder private func projectsButton(_ others: ViewLamp?) -> some View {
        #if os(iOS)
        let value = others.map { $0 == .waiting ? "Another view needs you" : "Another view is working" } ?? ""
        Button { model.rail.reveal() } label: { projectsIcon(others) }
            .buttonStyle(.borderless)
            .accessibilityLabel("Projects")
            .accessibilityValue(value)
        #else
        let rail = model.rail
        let dot = ProjectsRail.dot(others, open: rail.open)
        let value = [rail.open ? "Expanded" : "Collapsed", dot == nil ? nil : "A chat in another view needs you"].compactMap { $0 }.joined(separator: ", ")
        Button { organise?.saveRailName(); rail.toggle() } label: {
            PageIconShape.panelLeft.image().sidebarToggle(open: rail.open)
                .overlay(alignment: .topTrailing) { if let dot { toggleDot(dot) } }
        }
        .buttonStyle(.borderless)
        .focused($toggleFocused)
        .help("Projects (\u{2318}B)")
        .accessibilityLabel("Projects")
        .accessibilityValue(value)
        // The page hands focus back to the button when the rail closes with the focus in it, and otherwise leaves the focus where it is.
        .onChange(of: rail.open) { was, now in if was && !now && rail.holdsFocus { toggleFocused = true } }
        #endif
    }

    /// The page's `.projects-toggle .dot`: half a rem, ringed in the sidebar's colour, with a glow.
    /// Its place is measured from the corner of the page's button.
    private func toggleDot(_ lamp: ViewLamp) -> some View {
        let rem = GhostMetrics.current.rem
        return Circle().fill(lamp.color)
            .frame(width: 0.5 * rem, height: 0.5 * rem)
            .background {
                // Only the dot casts the glow, from under the ring, so the ring keeps the sidebar's colour.
                Circle().fill(Color.ghost.sidebar).padding(-2)
                    .background { Circle().fill(lamp.color).shadow(color: lamp.color.opacity(0.45), radius: 0.25 * rem) }
            }
            .padding(.top, 0.45 * rem)
            .padding(.trailing, 0.4 * rem)
    }

    var body: some View {
        let index = model.index ?? SessionIndex()
        let others = SidebarOutline.othersLamp(shown: SidebarOutline.view(state.project, in: index), in: index)
        HStack(spacing: 0) {
            projectsButton(others)
            HStack(spacing: markGap) {
                ShellMark().frame(width: 24 * k, height: 24 * k).foregroundStyle(Color.ghost.sidebarForeground)
                #if os(iOS)
                // The page's .brand h1: its own letter shapes, 2rem tall.
                Wordmark().fill(Color.ghost.sidebarForeground).aspectRatio(3440.0 / 1742.0, contentMode: .fit).frame(height: 32)
                #else
                // The page's .brand h1: 32pt tall, two lines of regular caps on an 18.4pt pitch.
                VStack(alignment: .leading, spacing: 0) {
                    Text("GHOST").frame(height: 18.4 * k)
                    Text("SHELL").frame(height: 18.4 * k)
                }
                .font(.geist(19 * k, weight: .regular, relativeTo: .title3)).tracking(1.2 * k)
                .foregroundStyle(Color.ghost.sidebarForeground)
                .dynamicTypeSize(.large)
                .frame(height: 32 * k, alignment: .top)
                #endif
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("GhostShell")
            .padding(.leading, brandInset)
            Spacer(minLength: 0)
            actions
        }
        .padding(.leading, leading)
        .padding(.trailing, trailing)
        .padding(.vertical, GhostMetrics.current.touch ? 0 : 8)
        // The page's `.list-head` is 3.25rem tall, which leaves the iPhone's 44pt buttons 4pt above and below.
        .frame(minHeight: 3.25 * GhostMetrics.current.rem)
    }

    /// The page's .list-actions: two 2rem icon-sm buttons a quarter rem apart. A Mac borderless menu sizes to its glyph, so each takes the button's box.
    private var actions: some View {
        let rem = GhostMetrics.current.rem
        let box: CGFloat? = GhostMetrics.current.touch ? nil : 2 * rem
        return HStack(spacing: GhostMetrics.current.touch ? 0 : 0.25 * rem) {
            Menu {
                Button { model.newSession() } label: { Label("New session", page: .messageSquarePlus) }
                Button { model.navigator.startSession(NewSessionStart()) } label: { Label("New session in Home", page: .messageSquarePlus) }
                // The list has to have loaded for a group to go in it, as on the page.
                if model.hasLoaded { Button { organise?.newGroup() } label: { Label("New group", page: .folderPlus) } }
            } label: {
                // An image, as a Mac borderless menu draws no shape in its label.
                PageIconShape.headerPlus.image(size: rem).foregroundStyle(Color.ghost.sidebarForeground)
                    // The page's icons are 40pt apart, closer than two 44pt squares, so the plus sits 4pt right in its own.
                    .padding(.leading, GhostMetrics.current.touch ? 8 : 0)
                    .sidebarIconTouch()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: box, height: box)
            .help("New session or group (\u{2318}N)")
            .accessibilityLabel("New session or group")
            Button { model.navigator.openSearch() } label: {
                PageIcon(.headerFind, size: rem).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            }
            .buttonStyle(.borderless)
            .frame(width: box, height: box)
            .accessibilityLabel("Search")
        }
    }
}

extension ViewLamp {
    /// The page's colours: warning for waiting, success for working.
    var color: Color { self == .waiting ? Color.ghost.warning : Color.ghost.successForeground }
}
