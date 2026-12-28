import GhostShellKit
import SwiftUI

/// The list itself. One chosen row opens its session, and several stay chosen for bulk actions.
struct SidebarList: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    @State private var archived: [SessionRow] = []
    @State private var list = CGRect.zero
    @State private var sectionsTop: CGFloat?
    @State private var blockTop: CGFloat?
    @State private var fill: CGFloat = 0

    private var searching: Bool { !state.query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var namingGroup: Bool { organise.naming?.target == .newGroup && organise.naming?.inline == true }

    var body: some View {
        @Bindable var state = state
        let index = model.index ?? SessionIndex()
        let hits = searching ? SidebarOutline.search(state.query, in: index, archived: archived) : SearchHits()
        let sections = searching ? [] : SidebarOutline.sections(index, view: state.project, idleRoutines: state.idleRoutines)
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
                // One list serves both the sections and the hits, so typing in the search field never swaps the list under it and drops its focus.
                List(selection: $state.selection) {
                    NewGroupRow()
                    if searching {
                        SearchSections(hits: hits)
                    } else {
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
                    } else if searching, hits.sessions.isEmpty, hits.subSessions.isEmpty, hits.archived.isEmpty {
                        EmptyNotice(noGroups: false, searching: true)
                    } else if !searching, sections.isEmpty {
                        EmptyNotice(noGroups: noGroups)
                    }
                }
            }
        }
        #if os(macOS)
        // The AppKit list draws above any overlay, so it fades with the dim instead of being covered by it.
        .opacity(model.navigator.overlay == nil ? 1 : 1 - model.navigator.overlayDim)
        #endif
        // The archive is read when the search opens and not again while it stays open, as on the page.
        .task(id: searching) { if searching { archived = (try? await model.client?.archivedSessions()) ?? [] } }
        .onChange(of: state.selection) { _, chosen in
            if !state.editing, chosen.count == 1, let id = chosen.first, id != model.navigator.selectedSessionID { model.navigator.openSession(id) }
        }
        #if os(iOS)
        .modifier(ScrollToRevealed())
        #endif
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            if let id, !state.selection.contains(id) { state.selection = [id] } else if id == nil { state.selection = [] }
            if let id { reveal(id) }
        }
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

#if os(iOS)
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
#endif
