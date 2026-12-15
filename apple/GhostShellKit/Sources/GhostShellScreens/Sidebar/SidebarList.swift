import GhostShellKit
import SwiftUI

/// The list itself. One chosen row opens its session, and several stay chosen for bulk actions.
struct SidebarList: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        @Bindable var state = state
        let index = model.index ?? SessionIndex()
        let sections = SidebarOutline.sections(index, view: state.project, idleRoutines: state.idleRoutines)
        let noGroups = SidebarOutline.hasNoGroups(index, view: state.project)
        Group {
            if !model.hasLoaded {
                // The page's `<p class="quiet pad">`: the words, in the list's place, until the first list arrives.
                let rem = GhostMetrics.current.rem
                Text(model.connection == .unreachable ? "Could not load sessions: \(GhostShellError.unreachable.errorDescription ?? "")" : "Loading sessions")
                    .font(.geist(rem, relativeTo: .body))
                    .foregroundStyle(Color.ghost.mutedForeground)
                    .padding(rem)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.ghost.sidebar)
            } else {
                List(selection: $state.selection) {
                    NewGroupRow()
                    if SidebarOutline.view(state.project, in: index) == nil { HomeTopSectionsSlot() }
                    SidebarSections(sections: sections)
                    if noGroups, !sections.isEmpty { noGroupsNotice }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .overlay {
                    // A new group's field sits in the list, so the empty notice keeps out of its way.
                    if organise.naming?.target == .newGroup, organise.naming?.inline == true {
                        EmptyView()
                    } else if sections.isEmpty {
                        EmptyNotice(noGroups: noGroups)
                    }
                }
            }
        }
        #if os(macOS)
        // The AppKit list draws above any overlay, so it fades with the dim instead of being covered by it.
        .opacity(model.navigator.overlay == nil ? 1 : 1 - model.navigator.overlayDim)
        #endif
        .onChange(of: state.selection) { _, chosen in
            if !state.editing, chosen.count == 1, let id = chosen.first, id != model.navigator.selectedSessionID { model.navigator.openSession(id) }
        }
        .modifier(ScrollToRevealed())
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            if let id, !state.selection.contains(id) { state.selection = [id] } else if id == nil { state.selection = [] }
            if let id { reveal(id) }
        }
    }

    private var noGroupsNotice: some View {
        Text(GhostMetrics.current.touch ? "No groups yet. Tap + to make one." : "No groups yet. Use + to make one.")
            .font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.sidebarMuted).padding(.leading, 6).sidebarListRow().selectionDisabled()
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
