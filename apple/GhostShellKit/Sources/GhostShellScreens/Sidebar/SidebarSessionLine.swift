import GhostShellKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// One session in the list, with its tooltip and the slots every row carries. `title` overrides the row's own, as a routine's runs do.
struct SessionLine: View {
    @Environment(AppModel.self) private var app
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    let row: SessionRow
    var title: String?
    var dot: SessionDot?
    var fold: RowFold?
    var nested = false
    var first = false
    var last = false
    /// A parent's row has a button that starts a session under it, as the page's has.
    var startsUnder = false
    /// Words at the row's end for a run that is not timed, with `tip` ahead of the tooltip, as a routine's queued retry has.
    var note: String?
    var tip: String?
    /// Names this line, so Move to opened from it is drawn here and not on another line that shows the same session.
    @State private var line = UUID()

    var body: some View {
        let shown = title ?? row.title
        if let naming = organise.naming, naming.target == .session(row.id) {
            SidebarNameField(naming: naming).id(naming.id).padding(.leading, nested ? 19 : 0).sidebarListRow()
        } else {
            SidebarSessionRow(row: row, title: shown, dot: dot ?? row.dot, fold: fold, nested: nested, first: first, last: last, startsUnder: startsUnder, note: note, tip: tip)
                .tag(row.id)
                .contextMenu { SessionRowMenuSlot(row: row) }
                .modifier(RenameOnDoubleClick(row: row))
                .modifier(SessionRowSlot(row: row))
                .modifier(ArchiveSwipe(row: row))
                .sidebarListRow(picked: state.isHighlighted(row.id, open: app.navigator.selectedSessionID) || state.menuRow == row.id, ringed: state.ring == WalkStop.key(.session, row.id))
                .environment(\.findAnchor, .line(line))
                #if os(macOS)
                .findPopover(.line(line), organise)
                #endif
        }
    }
}

/// A double click on a row renames it, after the first click has opened it as usual. A click with a key held is left alone, as on the page. Not on a phone.
private struct RenameOnDoubleClick: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(OrganiseModel.self) private var organise
    let row: SessionRow

    func body(content: Content) -> some View {
        #if os(macOS)
        content.simultaneousGesture(TapGesture(count: 2).onEnded {
            guard NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return }
            let index = app.index ?? SessionIndex()
            if let routine = titledRoutine(index, row.id) { organise.rename(row, routine: routine) } else if !isEarlierRun(index, row.id) { organise.rename(row) }
        })
        #else
        content
        #endif
    }
}

/// The page's swipe to archive, from either edge with a full swipe taking it. A row with a chat running in it or below it asks first. Touch only, as on the page.
/// It is off while rows are being chosen, as the page turns its swipe off then.
private struct ArchiveSwipe: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    let row: SessionRow
    /// Drawn once, as the list builds both swipe edges for every row.
    private static let archiveIcon = PageIconShape.archive.image(size: 20)

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: true) { archiveButton }
            .swipeActions(edge: .leading, allowsFullSwipe: true) { archiveButton }
    }

    @ViewBuilder private var archiveButton: some View {
        if GhostMetrics.current.touch, !state.editing, !row.archived {
            Button { organise.archive(row, asksFirst: true) } label: { Self.archiveIcon }
                .tint(Color.ghost.success)
                .accessibilityLabel("Archive")
        }
    }
}

/// A list of rows where a head with nested sessions gets a fold control and, while open, its children one level in.
struct FamilyRows: View {
    @Environment(SidebarState.self) private var state
    let rows: [SessionRow]

    var body: some View {
        ForEach(rows) { row in
            if row.children.isEmpty {
                SessionLine(row: row)
            } else {
                let open = state.isUnfolded(row.id)
                let note = SidebarOutline.familyNote(row)
                SessionLine(row: row, dot: open ? nil : note.dot,
                            fold: RowFold(open: open, label: open ? SidebarOutline.nested(row.children.count) : note.label) { state.setUnfolded(row.id, !open) },
                            startsUnder: true)
                if open { ForEach(row.children) { SessionLine(row: $0, nested: true, first: $0.id == row.children.first?.id, last: $0.id == row.children.last?.id) } }
            }
        }
    }
}

/// A routine's latest run under the routine's title, and its earlier runs under their dates while the fold is open.
struct RoutineRows: View {
    @Environment(SidebarState.self) private var state
    @Environment(AppModel.self) private var model
    let routine: OutlineRoutine

    var body: some View {
        // A routine with a queued retry says so on its row, as the page's does.
        let queued = model.routines.routine(routine.id).flatMap { $0.enabled && $0.retry != nil ? $0 : nil }
        let open = state.openEarlier.contains(routine.id)
        let n = routine.earlier.count
        SessionLine(row: routine.latest, fold: n == 0 ? nil : RowFold(open: open, label: "\(n) earlier run\(n == 1 ? "" : "s")") {
            if open { state.openEarlier.remove(routine.id) } else { state.openEarlier.insert(routine.id) }
        }, note: queued?.retry.map { retryWords($0) }, tip: queued.flatMap { retryTip($0) })
        if open {
            ForEach(routine.earlier) { SessionLine(row: $0, title: SidebarOutline.when($0.lastActivityAt), nested: true, first: $0.id == routine.earlier.first?.id, last: $0.id == routine.earlier.last?.id) }
        }
    }
}
