import CoreTransferable
import GhostShellKit
import SwiftUI
import UniformTypeIdentifiers

/// What a drag carries: sessions, or a group's heading when `group` is set. It travels as JSON, so text dragged in from elsewhere is never taken for either.
struct DraggedSessions: Codable, Transferable {
    var sessions: [String]
    var group: String?
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}

/// A drag source on a session row, and a drop target that nests what is dropped under it. A row in a selection of several drags them all.
struct RowDragDrop: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    let row: SessionRow
    @State private var targeted = false

    func body(content: Content) -> some View {
        // A test run sets `still`: while a draggable row's menu is open, iOS 27's test runner waits 60s a step on its lift animation.
        if row.archived || LiveMotion.still {
            content
        } else {
            content
                .draggable(organise.lifted(carried))
                .dropDestination(for: DraggedSessions.self) { items, _ in
                    let ids = items.flatMap(\.sessions)
                    guard row.routine == nil, !ids.isEmpty else { return false }
                    organise.drop(ids, onRow: row)
                    return true
                } isTargeted: { targeted = $0 && row.routine == nil }
                .overlay { if targeted, organise.hintsNest(on: row) { hint } }
        }
    }

    @ViewBuilder private var hint: some View {
        #if os(iOS)
        NestHint(refused: organise.refusesNest(on: row))
        #else
        DropRing(corner: 5)
        #endif
    }

    // Several are carried only when the server takes a write of several, as on the page.
    private var carried: [String] {
        guard organise.features.many, state.selection.count > 1, state.selection.contains(row.id) else { return [row.id] }
        return organise.ordered(state.selection)
    }
}

/// A drop target on a heading. Pinned, the loose lists and groups take sessions. Routines do not. A group's heading is also a handle, and takes another
/// group's heading to put it above or below.
struct HeadingDrop: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading
    @State private var targeted = false
    @State private var height: CGFloat = 0

    private var droppable: Bool {
        switch heading.kind {
        case .pinned, .started, .ungrouped, .other, .group: true
        case .routines, .routineHeading: false
        }
    }

    func body(content: Content) -> some View {
        if droppable, !LiveMotion.still {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .modifier(GroupHandle(heading: heading))
                .dropDestination(for: DraggedSessions.self) { items, location in
                    organise.endDrag()
                    if let carried = items.compactMap(\.group).first {
                        guard let group = heading.group else { return false }
                        return organise.dropGroup(carried, on: group, below: location.y > height / 2)
                    }
                    let ids = items.flatMap(\.sessions)
                    guard !ids.isEmpty else { return false }
                    organise.drop(ids, onSection: heading.id)
                    return true
                } isTargeted: { targeted = $0 }
                .background { if targeted { DropRing(corner: 4) } }
        } else {
            content
        }
    }
}

/// Makes a group's heading a handle when the group can be ordered among others or moved to another view, as the page does.
private struct GroupHandle: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading

    func body(content: Content) -> some View {
        #if os(iOS)
        if heading.kind == .group, let group = heading.group, organise.canGrab(group) {
            content.draggable(organise.liftedGroup(group.id))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if os(iOS)
/// The row under a drag: a ring and the page's words for what a drop would do.
private struct NestHint: View {
    let refused: Bool

    var body: some View {
        let tint = refused ? Color.ghost.destructive : Color.accentColor
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 5).strokeBorder(tint, lineWidth: 2).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            Text(refused ? "Can\u{2019}t nest" : "Nest here")
                .font(.geist(12, weight: .medium, relativeTo: .caption)).foregroundStyle(tint).padding(.trailing, 12)
        }
        .allowsHitTesting(false)
    }
}
#endif

private struct DropRing: View {
    let corner: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: corner)
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: corner))
            .allowsHitTesting(false)
    }
}

/// The page's Move strip: while a group's heading is carried, these chips stand where the header is, one for each view the group can move to.
struct MoveStrip: View {
    @Environment(OrganiseModel.self) private var organise
    @State private var over: String?

    var body: some View {
        if let id = organise.carryingGroup, let group = organise.index.groups.first(where: { $0.id == id }),
           case let moves = OrganiseRules.moveTargets(organise.index.projects, group), !moves.isEmpty {
            HStack(spacing: 8) {
                Text("Move to").font(.geist(12, weight: .medium, relativeTo: .caption)).foregroundStyle(Color.ghost.sidebarMuted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(moves) { move in
                            let name = move.label.replacingOccurrences(of: "Move to ", with: "")
                            let hot = over == (move.project ?? "")
                            Text(name)
                                .font(.geist(13, weight: .medium, relativeTo: .footnote)).foregroundStyle(Color.ghost.sidebarForeground).lineLimit(1)
                                .padding(.horizontal, 12).frame(minHeight: 32)
                                .background(hot ? Color.accentColor.opacity(0.2) : Color.ghost.sidebarAccent, in: GhostShape(GhostRadius.md))
                                .overlay(GhostShape(GhostRadius.md).strokeBorder(hot ? Color.accentColor : Color.ghost.sidebarBorder, lineWidth: hot ? 2 : 1))
                                .dropDestination(for: DraggedSessions.self) { items, _ in
                                    organise.endDrag()
                                    guard items.contains(where: { $0.group == group.id }) else { return false }
                                    organise.move(group, toProject: move.project)
                                    return true
                                } isTargeted: { if $0 { over = move.project ?? "" } else if over == (move.project ?? "") { over = nil }; organise.keepDrag() }
                                .accessibilityLabel(move.label)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: GhostMetrics.current.target, alignment: .leading)
            .background(Color.ghost.sidebar)
            // A drag that ends away from every chip sends no word, so the strip goes after a quiet spell.
            .task(id: organise.dragStamp) {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { organise.endDrag() }
            }
        }
    }
}

extension OrganiseModel {
    /// Whether a group's heading can be carried: it can be ordered among several, or moved to another view.
    func canGrab(_ group: SessionGroup) -> Bool {
        let beside = OrganiseRules.groups(index, view: view).count > 1
        return (features.groupEdits && beside) || !OrganiseRules.moveTargets(index.projects, group).isEmpty
    }

    /// The payload of a row drag, read when the drag lifts. It notes what is carried so a row under it can say whether it takes a nest.
    func lifted(_ ids: [String]) -> DraggedSessions {
        Task { @MainActor in carrying = ids; carryingGroup = nil; keepDrag() }
        return DraggedSessions(sessions: ids)
    }

    func liftedGroup(_ id: String) -> DraggedSessions {
        Task { @MainActor in carrying = []; carryingGroup = id; keepDrag() }
        return DraggedSessions(sessions: [], group: id)
    }

    func endDrag() { carrying = []; carryingGroup = nil }

    /// Starts the strip's wait again, which a chip under the finger does by being entered or left.
    func keepDrag() { dragStamp = UUID() }

    /// Whether the row under a drag says what a drop would do. A carried group's heading nests nothing, and a drop of one session on itself, below itself or into its own family changes nothing.
    func hintsNest(on target: SessionRow) -> Bool {
        guard carryingGroup == nil, let first = carrying.first else { return false }
        guard carrying.count == 1, let row = OrganiseRules.find(index, first) else { return true }
        return !OrganiseRules.nestsNothing(index, row, under: target.id)
    }

    /// The page says "Can't nest" only for a carried selection that the server would refuse.
    func refusesNest(on target: SessionRow) -> Bool {
        carrying.count > 1 && OrganiseRules.refuseNest(index, carrying, under: target.id) != nil
    }

    /// A group dropped on another group's heading lands above or below it, among the groups of the view.
    func dropGroup(_ id: String, on other: SessionGroup, below: Bool) -> Bool {
        let ids = OrganiseRules.groups(index, view: view).map(\.id)
        guard features.groupEdits, id != other.id, ids.contains(id), ids.contains(other.id), let group = index.groups.first(where: { $0.id == id }) else { return false }
        order(group, dropOn: other, below ? .after : .before)
        return true
    }

    /// A drop on a heading moves one session the way the page does, or several in one write.
    func drop(_ ids: [String], onSection section: String) {
        if ids.count > 1 { return moveMany(ids, section: section) }
        if let row = OrganiseRules.find(index, ids.first) { place(row, section: section) }
    }

    /// A drop on a row nests under it. Several that cannot nest there say why, and one that would change nothing sends nothing.
    func drop(_ ids: [String], onRow target: SessionRow) {
        if ids.count > 1 { return nestMany(ids, under: target.id) }
        if let row = OrganiseRules.find(index, ids.first) { nest(row, under: target.id) }
    }
}
