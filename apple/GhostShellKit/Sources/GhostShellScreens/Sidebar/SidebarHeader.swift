import GhostShellKit
import SwiftUI

/// Above the list, as the page draws it: the top bar, the search field when it is open, and the server's warning when it has one.
struct SidebarHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @State private var searching = false
    @FocusState private var focused: Bool
    private let metrics = GhostMetrics.current

    private func close() {
        searching = false
        state.query = ""
    }

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            SidebarTopBar(searching: $searching)
            if searching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.ghost.sidebarMuted).accessibilityHidden(true)
                    TextField("Search", text: $state.query)
                        .textFieldStyle(.plain)
                        .font(.geist(metrics.rowFont, relativeTo: .body))
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onEscape { close() }
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted).sidebarIconTouch()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Close search")
                }
                .padding(.leading, 10)
                .frame(minHeight: metrics.target)
                .background(Color.ghost.background, in: RoundedRectangle(cornerRadius: GhostRadius.md))
                .overlay(RoundedRectangle(cornerRadius: GhostRadius.md).strokeBorder(Color.ghost.input, lineWidth: 1))
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
                .onAppear { focused = true }
            }
            #if os(macOS)
            // The iPhone's tab is https://github.com/kulesy/ghostshell/issues/346.
            ChipsTab()
            #endif
            if let problem = model.index?.problem {
                // The page's .problem: 14px text on a 1.5 line, 0.6rem by 0.75rem inside, 0.5rem out at the sides and below.
                Text("\(problem).")
                    .font(.geist(14, relativeTo: .footnote))
                    .lineSpacing(0.16 * 14)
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
        #endif
    }
}

/// The page's top bar: the projects button, the wordmark, then New and search.
struct SidebarTopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise: OrganiseModel?
    @Binding var searching: Bool
    #if os(macOS)
    @FocusState private var toggleFocused: Bool
    #endif
    private let k = GhostMetrics.current.rem / 16
    // The page's `.list-head` pads 0.5rem with a 0.5rem gap, and `.brand` puts 0.375rem after the mark. The iPhone keeps its own.
    #if os(macOS)
    private let leading = 0.5 * GhostMetrics.current.rem
    private let brandInset = 0.5 * GhostMetrics.current.rem
    private let markGap = 0.375 * GhostMetrics.current.rem
    #else
    private let leading: CGFloat = 4
    private let brandInset: CGFloat = 0
    private let markGap: CGFloat = 8
    #endif

    private func projectsIcon(_ others: ViewLamp?) -> some View {
        PageIcon(.panelLeft).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            .overlay(alignment: .topTrailing) {
                if let others { Circle().fill(others.color).frame(width: 8, height: 8).padding(9) }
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

    #if os(macOS)
    /// The page's `.projects-toggle .dot`: half a rem, ringed in the sidebar's colour, with a glow.
    private func toggleDot(_ lamp: ViewLamp) -> some View {
        let rem = GhostMetrics.current.rem
        return Circle().fill(lamp.color)
            .frame(width: 0.5 * rem, height: 0.5 * rem)
            .background(Circle().fill(Color.ghost.sidebar).padding(-2))
            .shadow(color: lamp.color.opacity(0.45), radius: 0.25 * rem)
            .padding(.top, 0.45 * rem)
            .padding(.trailing, 0.4 * rem)
    }
    #endif

    var body: some View {
        let index = model.index ?? SessionIndex()
        let others = SidebarOutline.othersLamp(shown: SidebarOutline.view(state.project, in: index), in: index)
        HStack(spacing: 0) {
            projectsButton(others)
            HStack(spacing: markGap) {
                ShellMark().frame(width: 24 * k, height: 24 * k).foregroundStyle(Color.ghost.sidebarForeground)
                // The page's .brand h1: 32pt tall, two lines of regular caps on an 18.4pt pitch.
                VStack(alignment: .leading, spacing: 0) {
                    Text("GHOST").frame(height: 18.4 * k)
                    Text("SHELL").frame(height: 18.4 * k)
                }
                .font(.geist(19 * k, weight: .regular, relativeTo: .title3)).tracking(1.2 * k)
                .foregroundStyle(Color.ghost.sidebarForeground)
                .dynamicTypeSize(.large)
                .frame(height: 32 * k, alignment: .top)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("GhostShell")
            .padding(.leading, brandInset)
            Spacer(minLength: 0)
            Menu {
                Button { model.navigator.show { NewSessionScreen(group: model.newSessionGroup()) } } label: { Label("New session", page: .messageSquarePlus) }
                Button { model.navigator.show { NewSessionScreen(group: nil) } } label: { Label("New session in Home", page: .messageSquarePlus) }
                // The list has to have loaded for a group to go in it, as on the page.
                if model.hasLoaded { Button { organise?.newGroup() } label: { Label("New group", page: .folderPlus) } }
            } label: {
                Image(systemName: "plus").font(.system(size: 17)).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel("New")
            Button { if searching { state.query = "" }; searching.toggle() } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel("Search")
        }
        .padding(.leading, leading)
        .padding(.trailing, 4)
        .padding(.vertical, GhostMetrics.current.touch ? 0 : 8)
    }
}

extension ViewLamp {
    /// The page's colours: warning for waiting, success for working.
    var color: Color { self == .waiting ? Color.ghost.warning : Color.ghost.successForeground }
}
