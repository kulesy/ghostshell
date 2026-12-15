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
                Text(model.connection == .unreachable ? "Could not load sessions: \(GhostShellError.unreachable.errorDescription ?? "")" : "Loading sessions")
                    .font(.geist(rem, relativeTo: .body))
                    .foregroundStyle(Color.ghost.mutedForeground)
                    .padding(rem)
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
                            EmptyNotice(noGroups: true, inRow: true)
                                .frame(minHeight: fill, idealHeight: fill)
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
                .modifier(RingScroll())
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
        #if os(macOS)
        .onChange(of: state.selection) { _, chosen in
            // A selection this model set itself is not a click. Whether or not it matches, the mark goes, so one that ended with no change cannot swallow a later click.
            let own = state.settled == chosen
            state.settled = nil
            if own { return }
            let open = model.navigator.selectedSessionID
            if chosen.count == 1, let id = chosen.first {
                // A plain click opens the row, makes it the anchor and ends any pick, as the page's does.
                state.pick = PickRules.anchorAt(state.pick, id)
                state.setSelection(chosen, picking: false)
                guard id != open else { return }
                // An arrow key walked here, so the prompt box takes the focus on the session it opens and the list keeps its arrows.
                if NSApp.currentEvent?.type == .keyDown { state.walking = true }
                model.navigator.openSession(id)
            } else if chosen.isEmpty {
                state.setSelection(state.picking ? Set(open.map { [$0] } ?? []) : [], picking: false)
            } else {
                // Several rows chosen by the list itself, such as through accessibility, are a pick.
                state.setSelection(chosen, picking: true)
            }
        }
        // A pick holds only rows that are drawn, so a fold, a reload or an archive elsewhere takes its rows out of it, as the page's prune does.
        .onChange(of: organise.drawn().flatMap(\.rows)) { _, order in
            let now = state.pickNow(order)
            let kept = PickRules.prune(now, order)
            if state.picking, kept != now { state.apply(kept, open: model.navigator.selectedSessionID) } else { state.pick = kept }
        }
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            // A pick stays through a session opening elsewhere, since the open chat is not part of it.
            if !state.picking, state.selection != (id.map { [$0] } ?? []) { state.setSelection(id.map { [$0] } ?? [], picking: false) }
            if let id { reveal(id) }
        }
        .background(ListProbe(state: state))
        #else
        .onChange(of: state.selection) { _, chosen in
            if !state.editing, chosen.count == 1, let id = chosen.first, id != model.navigator.selectedSessionID { model.navigator.openSession(id) }
        }
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            if let id, !state.selection.contains(id) { state.selection = [id] } else if id == nil { state.selection = [] }
            if let id { reveal(id) }
        }
        #endif
    }

    #if os(macOS)
    /// Which key the person holds as the list's selection changes: Cmd or Shift makes a pick, and no key is a plain click or an arrow.
    private static func click() -> MacPick.Click {
        let flags = NSEvent.modifierFlags
        return flags.contains(.command) ? .command : flags.contains(.shift) ? .shift : .plain
    }
    #endif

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

#if os(macOS)
/// Gives the sidebar state the list's own frame, which a key reads to know the table it lands in is this one.
private struct ListProbe: NSViewRepresentable {
    let state: SidebarState

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        state.listView = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { state.listView = view }
}
#endif

/// Scrolls the list to the stop the focus ring lands on, only as far as it takes to show it, as the page's `scrollIntoView({ block: 'nearest' })` does.
private struct RingScroll: ViewModifier {
    @Environment(SidebarState.self) private var state

    func body(content: Content) -> some View {
        #if os(macOS)
        ScrollViewReader { proxy in
            content.onChange(of: state.ring) { _, key in
                guard let key, let at = key.firstIndex(of: ":") else { return }
                proxy.scrollTo(String(key[key.index(after: at)...]))
            }
        }
        #else
        content
        #endif
    }
}
