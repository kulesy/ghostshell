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
            #if os(macOS)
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
    private let k = GhostMetrics.current.rem / 16

    private func projectsIcon(_ others: ViewLamp?) -> some View {
        PageIcon(.panelLeft).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            .overlay(alignment: .topTrailing) {
                if let others { Circle().fill(others.color).frame(width: 8, height: 8).padding(9) }
            }
    }

    /// A phone opens the projects panel, a left sheet. The Mac keeps a menu.
    @ViewBuilder private func projectsButton(_ others: ViewLamp?) -> some View {
        let value = others.map { $0 == .waiting ? "Another view needs you" : "Another view is working" } ?? ""
        #if os(iOS)
        Button { state.projectsOpen = true } label: { projectsIcon(others) }
            .buttonStyle(.borderless)
            .accessibilityLabel("Projects")
            .accessibilityValue(value)
        #else
        Menu {
            ViewMenuContent()
        } label: {
            // A Mac borderless menu draws only its label's text and image, so a drawn PageIcon would leave no button.
            PageIconShape.panelLeft.image().foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel("Projects")
        .accessibilityValue(value)
        #endif
    }

    var body: some View {
        let index = model.index ?? SessionIndex()
        let others = SidebarOutline.othersLamp(shown: SidebarOutline.view(state.project, in: index), in: index)
        HStack(spacing: 0) {
            projectsButton(others)
            HStack(spacing: 8) {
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
            Button {
                #if os(iOS)
                state.searchOpen = true
                #else
                if searching { state.query = "" }
                searching.toggle()
                #endif
            } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel("Search")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, GhostMetrics.current.touch ? 0 : 8)
    }
}
