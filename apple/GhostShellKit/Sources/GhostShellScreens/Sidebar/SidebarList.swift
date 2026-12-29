import GhostShellKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The list itself. One chosen row opens its session, and several stay chosen for bulk actions.
struct SidebarList: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    @State private var list = CGRect.zero
    @State private var sectionsTop: CGFloat?
    @State private var blockTop: CGFloat?
    @State private var fill: CGFloat = 0

    private var namingGroup: Bool { organise.naming?.target == .newGroup && organise.naming?.inline == true }

    var body: some View {
        @Bindable var state = state
        let index = model.index ?? SessionIndex()
        let sections = SidebarOutline.sections(index, view: state.project, idleRoutines: state.idleRoutines)
        let noGroups = SidebarOutline.hasNoGroups(index, view: state.project)
        Group {
            if !model.hasLoaded {
                // The page's `<p class="quiet pad">`: the words, in the list's place, until the first list arrives.
                let rem = GhostMetrics.current.rem
                Text(model.loadError.map { "Could not load sessions: \($0)" } ?? "Loading sessions")
                    .font(.geist(rem, relativeTo: .body))
                    .ghostLeading(rem)
                    .foregroundStyle(Color.ghost.mutedForeground)
                    .padding(rem)
                    // A paragraph's own margin, which the page never resets here.
                    .padding(.top, rem)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.ghost.sidebar)
            } else {
                List(selection: $state.selection) {
                    NewGroupRow()
                    if SidebarOutline.view(state.project, in: index) == nil { HomeTopSectionsSlot() }
                    SidebarSections(sections: sections, top: noGroups ? { sectionsTop = $0 } : nil)
                    // The page's block takes the rest of the list under the sections, and keeps out of a new group's field.
                    if noGroups, !sections.isEmpty, !namingGroup {
                        // Never shorter than its own words, so a low window scrolls to the rest.
                        FillHeight(least: fill) { EmptyNotice(noGroups: true, inRow: true) }
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { blockTop = $0 }
                            .sidebarListRow().selectionDisabled()
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { list = $0 }
                .onChange(of: [list.minY, list.height, sectionsTop ?? 0, blockTop ?? 0]) { fillRest() }
                .overlay {
                    // A new group's field sits in the list, so the empty notice keeps out of its way.
                    if namingGroup {
                        EmptyView()
                    } else if sections.isEmpty {
                        EmptyNotice(noGroups: noGroups)
                    }
                }
            }
        }
        .onChange(of: state.selection) { _, chosen in
            guard !state.editing, chosen.count == 1, let id = chosen.first, id != model.navigator.selectedSessionID else { return }
            if openInBrowser(id) { state.selection = model.navigator.selectedSessionID.map { [$0] } ?? [] } else { model.navigator.openSession(id) }
        }
        .modifier(ScrollToRevealed())
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            if let id, !state.selection.contains(id) { state.selection = [id] } else if id == nil { state.selection = [] }
            if let id { reveal(id) }
        }
    }

    // A click or a tap on a session away on another computer opens it on claude.ai, and the chosen row stays. The arrow keys open its panel, as the page's walk does.
    private func openInBrowser(_ id: String) -> Bool {
        #if os(macOS)
        if NSApp.currentEvent?.type == .keyDown { return false }
        #endif
        guard let url = model.rows.first(where: { $0.id == id }).flatMap(LinkedRules.browser) else { return false }
        return ChatLinks.openInBrowser(.web(url))
    }

    // The first heading scrolls with the block, so the distance between them is what the sections take. A heading out of view stops reporting, so the last height stays.
    private func fillRest() {
        guard let sectionsTop, let blockTop, sectionsTop >= list.minY - 1, blockTop > sectionsTop else { return }
        fill = max(0, list.height - (blockTop - sectionsTop))
    }

    // Opening a session shows where it lives: its project's view, and its family unfolded. This happens once per open, not on later refreshes.
    private func reveal(_ id: String) {
        guard let index = model.index else { return }
        if case .view(let project) = SidebarOutline.holder(of: id, in: index), project != SidebarOutline.view(state.project, in: index) { state.project = project }
        if let parent = model.rows.first(where: { $0.id == id })?.parent, !state.isUnfolded(parent) { state.setUnfolded(parent, true) }
    }
}

/// Brings the group the search dialog chose to the top of the list once its view has drawn.
private struct ScrollToRevealed: ViewModifier {
    @Environment(SidebarState.self) private var state

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: state.revealing) {
                guard let id = state.revealing else { return }
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation { proxy.scrollTo(id, anchor: .top) }
                state.revealing = nil
            }
        }
    }
}
