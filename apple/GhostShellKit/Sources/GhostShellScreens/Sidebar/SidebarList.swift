import GhostShellKit
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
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
        let dropping = !organise.shownCarrying.isEmpty
        let sections = SidebarOutline.sections(index, view: state.project, idleRoutines: state.idleRoutines, dropping: dropping)
        let noGroups = SidebarOutline.hasNoGroups(index, view: state.project)
        let home = SidebarOutline.view(state.project, in: index) == nil
        Group {
            if !model.hasLoaded, model.loadError == nil {
                // The chat's loading state, in the list's place until the first list arrives.
                LoadState(background: Color.ghost.sidebar) {
                    ShellSpin(size: 1.5 * GhostMetrics.current.rem).foregroundStyle(Color.ghost.foreground)
                    Text("Loading sessions")
                }
                .accessibilityElement(children: .combine)
            } else if let error = model.loadError, !model.hasLoaded {
                // The page's `<p class="quiet pad">`: the words, in the list's place.
                let rem = GhostMetrics.current.rem
                Text("Could not load sessions: \(error)")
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
                    // Where the page draws its form: above Home's sections, and after a project's groups.
                    if home {
                        NewGroupRow().id(NewGroupRow.scrollID)
                        HomeTopSectionsSlot()
                    }
                    SidebarSections(sections: sections, top: noGroups ? { sectionsTop = $0 } : nil)
                    if !home { NewGroupRow().id(NewGroupRow.scrollID) }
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
                #if os(iOS)
                .onDrop(of: [.json], delegate: ProbeDrop())
                #endif
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { list = $0 }
                .onChange(of: [list.minY, list.height, sectionsTop ?? 0, blockTop ?? 0]) { fillRest() }
                .modifier(RingScroll())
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
                if openInBrowser(id) { state.setSelection(Set(open.map { [$0] } ?? []), picking: false); return }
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
        .onChange(of: organise.drawn().flatMap(\.rows)) { _, order in state.prunePick(order, open: model.navigator.selectedSessionID) }
        .modifier(ScrollToRevealed())
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            // A pick stays through a session opening elsewhere, since the open chat is not part of it.
            if !state.picking, state.selection != (id.map { [$0] } ?? []) { state.setSelection(id.map { [$0] } ?? [], picking: false) }
            if let id { reveal(id) }
        }
        .background(ListProbe(state: state))
        #else
        .onChange(of: state.selection) { _, chosen in
            guard !state.editing, chosen.count == 1, let id = chosen.first, id != model.navigator.selectedSessionID else { return }
            if openInBrowser(id) { state.selection = model.navigator.selectedSessionID.map { [$0] } ?? [] } else { model.navigator.openSession(id) }
        }
        // A drag that ends away from every target sends no word, so its hints go after a quiet spell. One still going brings them back over a target.
        .task(id: organise.over == nil && organise.hintsShown ? organise.dragStamp : nil) {
            guard organise.over == nil, organise.hintsShown else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { organise.dragHidden = true }
        }
        .modifier(ScrollToRevealed())
        .onChange(of: model.navigator.selectedSessionID) { _, id in
            if let id, !state.selection.contains(id) { state.selection = [id] } else if id == nil { state.selection = [] }
            if let id { reveal(id) }
        }
        #endif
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

/// Brings the group the search dialog chose to the top of the list once its view has drawn, and a new group's field into view.
private struct ScrollToRevealed: ViewModifier {
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise

    private var newGroup: UUID? { organise.naming?.target == .newGroup ? organise.naming?.id : nil }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: state.revealing) {
                guard let id = state.revealing else { return }
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation { proxy.scrollTo(id, anchor: .top) }
                state.revealing = nil
            }
            // No anchor scrolls only as far as it takes, as the page's `scrollIntoView({ block: 'nearest' })` does. The field takes focus once its row is drawn.
            .task(id: newGroup) {
                guard newGroup != nil else { return }
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { withAnimation { proxy.scrollTo(NewGroupRow.scrollID) } }
            }
            #if os(iOS)
            // The keyboard shortens the list after that scroll, so the field is brought back above it.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                if newGroup != nil { withAnimation { proxy.scrollTo(NewGroupRow.scrollID) } }
            }
            #endif
        }
    }
}

#if os(macOS)
/// Gives the sidebar state the list's own frame, which a key reads to know the table it lands in is this one.
private struct ListProbe: NSViewRepresentable {
    let state: SidebarState

    func makeNSView(context: Context) -> ListProbeView { ListProbeView(state: state) }
    func updateNSView(_ view: ListProbeView, context: Context) {}
}

/// Registers once it is in a window. The loading text and the list each have a probe, and SwiftUI can update the old one after the new one is made.
private final class ListProbeView: NSView {
    private weak var state: SidebarState?

    init(state: SidebarState) {
        self.state = state
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { state?.listView = self }
    }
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
