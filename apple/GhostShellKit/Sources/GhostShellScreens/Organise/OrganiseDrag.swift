import CoreTransferable
import GhostShellKit
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// What a drag carries: sessions, a group's heading when `group` is set, or a project's row when `project` is. It travels as JSON, so text dragged in from elsewhere is never taken for any of them.
struct DraggedSessions: Codable, Transferable, Sendable {
    var sessions: [String]
    var group: String?
    var project: String?
    enum Kind { case sessions, group, project }
    var kind: Kind { group != nil ? .group : project != nil ? .project : .sessions }
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}

/// What a drop under the pointer would do, which the place under it draws: a row's "Nest here", a section's ring, a line where a group or project would land,
/// or a ring on the view a group would move to (nil is Home).
enum DragOver: Equatable, Sendable {
    case nest(String)
    case section(String)
    case slot(DragSlot)
    case view(String?)
}

/// The section a strip of the list belongs to, so each strip draws its part of the page's ring and a drop on a row's edge lands in the section.
/// `last` is the strip that ends the section: a row's id, `hintID`, or nil when the heading does.
struct DropSection: Equatable {
    static let hintID = "drop-hint"
    var id: String?
    var last: String?
}

extension EnvironmentValues {
    @Entry var dropSection = DropSection()
}

#if os(macOS)
/// A drop target that asks the model what is under the pointer on each move, so the hint is drawn from the model's state and cleared with it.
struct SidebarDrop: DropDelegate {
    let organise: OrganiseModel
    /// Names this target, so one that is left after another is entered does not clear the other's hint.
    let place: String
    let over: @MainActor (CGPoint) -> DragOver?

    func validateDrop(info: DropInfo) -> Bool { organise.dragging && info.hasItemsConforming(to: [.json]) }

    func dropEntered(info: DropInfo) { organise.hover(over(info.location), at: place) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let target = over(info.location)
        organise.hover(target, at: place)
        return DropProposal(operation: target == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { organise.leave(place) }

    /// The model holds what is carried, so a drop reads it there. Anything dragged in from elsewhere never got this far, because nothing of ours is carried.
    func performDrop(info: DropInfo) -> Bool {
        let target = over(info.location)
        let payload = organise.carried
        organise.endDrag()
        guard let target, let payload else { return false }
        organise.take(payload, over: target)
        return true
    }
}

extension View {
    /// The page's `[data-over]`: the sidebar accent behind and a 2pt ring over.
    func dragRing(_ on: Bool, tint: Color = Color.ghost.ring) -> some View {
        background { if on { GhostShape(GhostRadius.md).fill(Color.ghost.sidebarAccent) } }
            .overlay { if on { GhostShape(GhostRadius.md).strokeBorder(tint, lineWidth: 2).allowsHitTesting(false) } }
    }

    /// The page's ring round a whole section, drawn in pieces: each strip fills with the accent and draws its sides, and the first and last round their corners.
    func sectionRing(_ on: Bool, top: Bool = false, bottom: Bool = false) -> some View {
        background { if on { RingPiece(top: top, bottom: bottom, stroked: false) } }
            .overlay { if on { RingPiece(top: top, bottom: bottom, stroked: true) } }
    }
}

/// One strip's part of the section ring. The page's rounded box is drawn taller than the strip and clipped to it, so only the first and last strip show a corner.
private struct RingPiece: View {
    let top: Bool
    let bottom: Bool
    let stroked: Bool

    var body: some View {
        let shape = GhostShape(GhostRadius.md)
        let reach: CGFloat = 24
        Color.clear
            .overlay {
                Group { if stroked { shape.strokeBorder(Color.ghost.ring, lineWidth: 2) } else { shape.fill(Color.ghost.sidebarAccent) } }
                    .padding(.top, top ? 0 : -reach).padding(.bottom, bottom ? 0 : -reach)
            }
            .clipped()
            .allowsHitTesting(false)
    }
}

/// The page's `.drop-hint`: a dashed line of words in a section with nothing in it, while sessions are carried.
struct DropHint: View {
    @Environment(OrganiseModel.self) private var organise
    let section: String

    var body: some View {
        let metrics = GhostMetrics.current
        Text("Drop here")
            .font(.geist(0.875 * metrics.rem, relativeTo: .body))
            .foregroundStyle(Color.ghost.mutedForeground)
            .frame(maxWidth: .infinity, minHeight: metrics.row)
            .overlay { GhostShape(GhostRadius.md).strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            .contentShape(Rectangle())
            .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "hint:\(section)") { _ in organise.carrying.isEmpty ? nil : .section(section) })
            .sectionRing(organise.ringed == section, bottom: true)
            .sidebarListRow()
            .selectionDisabled()
    }
}

/// What follows the pointer, in the page's lifted look: the accent, a 2pt ring and a shadow, with a count and a second card behind when several are carried.
/// It is built from plain values, because a drag preview does not inherit the environment.
/// A group's heading lifts as the heading it is, in bold capitals with its `sessions` count after the name, and not as a row.
struct DragPreview: View {
    let title: String
    let width: CGFloat
    let count: Int
    var sessions: Int?

    var body: some View {
        let metrics = GhostMetrics.current
        let shape = GhostShape(GhostRadius.md)
        let stack = 0.3125 * metrics.rem
        let lift = 0.4375 * metrics.rem
        let card = label(metrics)
            .padding(.leading, sessions == nil ? 8 : 6).padding(.trailing, 8)
            .frame(width: width, height: sessions == nil ? metrics.row : metrics.heading, alignment: .leading)
            .background(shape.fill(Color.ghost.sidebarAccent))
            .overlay(shape.strokeBorder(Color.ghost.ring, lineWidth: 2))
        ZStack(alignment: .topLeading) {
            if count > 1 { shape.fill(Color.ghost.sidebarAccent).overlay(shape.strokeBorder(Color.ghost.ring, lineWidth: 2)).frame(width: width, height: metrics.row).offset(x: stack, y: stack) }
            card.shadow(color: .black.opacity(0.1), radius: 8, x: 0, y: 5)
        }
        .opacity(0.96)
        .overlay(alignment: .topLeading) {
            if count > 1 {
                Text("\(count)")
                    .font(.geist(0.6875 * metrics.rem, weight: .semibold, relativeTo: .caption2))
                    .monospacedDigit()
                    .foregroundStyle(Color.ghost.primaryForeground)
                    .padding(.horizontal, 0.3125 * metrics.rem)
                    .frame(minWidth: 1.125 * metrics.rem, minHeight: 1.125 * metrics.rem)
                    .background(Capsule().fill(Color.ghost.primary))
                    .offset(x: -lift, y: -lift)
            }
        }
        .padding(.leading, lift + 4).padding(.top, lift + 4).padding(.trailing, stack + 12).padding(.bottom, stack + 12)
    }

    @ViewBuilder private func label(_ metrics: GhostMetrics) -> some View {
        if let sessions {
            HStack(spacing: 6) {
                Text(title).font(.geist(metrics.headingFont, weight: .semibold, relativeTo: .caption)).textCase(.uppercase).tracking(0.96)
                    .foregroundStyle(Color.ghost.sidebarForeground).lineLimit(1)
                Text("\(sessions)").font(.geist(metrics.countFont, relativeTo: .caption2)).monospacedDigit().foregroundStyle(Color.ghost.sidebarMuted)
            }
        } else {
            Text(title).font(.geist(metrics.rowFont, relativeTo: .body)).foregroundStyle(Color.ghost.sidebarForeground).lineLimit(1)
        }
    }
}

/// The page's line where a carried group or project would land.
struct DropLine: View {
    var body: some View {
        Color.ghost.ring.frame(height: 2).padding(.horizontal, 4).allowsHitTesting(false)
    }
}
#endif

/// A drag source on a session row, and a drop target that nests what is dropped under it. A row in a selection of several drags them all.
struct RowDragDrop: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    let row: SessionRow
    #if os(iOS)
    @State private var targeted = false
    #else
    @Environment(\.dropSection) private var section
    @State private var size = CGSize.zero
    #endif

    func body(content: Content) -> some View {
        // A test run sets `still`: while a draggable row's menu is open, iOS 27's test runner waits 60s a step on its lift animation. The Mac has no lift.
        if row.archived || (LiveMotion.still && Self.liftWaits) {
            content
        } else {
            #if os(iOS)
            content
                .draggable(organise.lifted(carried))
                .dropDestination(for: DraggedSessions.self) { items, _ in
                    let ids = items.flatMap(\.sessions)
                    guard row.routine == nil, !ids.isEmpty else { return false }
                    organise.drop(ids, onRow: row)
                    return true
                } isTargeted: { targeted = $0 && row.routine == nil }
                .overlay { if targeted, organise.hintsNest(on: row) { NestHint(refused: organise.refusesNest(on: row)) } }
            #else
            let nesting = organise.over == .nest(row.id)
            let refused = nesting && organise.refusesNest(on: row)
            // The preview is built from these, as it inherits no environment.
            let (title, width, count) = (row.title, self.size.width, carried.count)
            let (height, zone) = (self.size.height, section)
            content
                .onGeometryChange(for: CGSize.self) { $0.size } action: { self.size = $0 }
                .onDrag { organise.begin(sessions: carried) } preview: { DragPreview(title: title, width: width, count: count) }
                .opacity(lifted ? 0.4 : 1)
                .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "row:\(row.id)") { organise.dropOver(on: row, y: $0.y, height: height, section: zone.id) })
                .dragRing(nesting, tint: refused ? Color.ghost.destructive : Color.ghost.ring)
                .sectionRing(zone.id != nil && organise.ringed == zone.id, bottom: zone.last == row.id)
                .overlay { if nesting { NestHint(refused: refused) } }
                .overlay(alignment: .bottom) { if lineBelow { DropLine() } }
            #endif
        }
    }

    #if os(iOS)
    static let liftWaits = true
    #else
    static let liftWaits = false
    #endif

    // Several are carried only when the server takes a write of several, as on the page.
    private var carried: [String] {
        guard organise.features.many, state.selection.count > 1, state.selection.contains(row.id) else { return [row.id] }
        return organise.ordered(state.selection)
    }

    #if os(macOS)
    /// Carried sessions dim with the ones nested under them, and a carried group over all of its rows, as the page does.
    private var lifted: Bool {
        organise.liftedRows.contains(row.id) || (organise.carryingGroup != nil && organise.group(holding: row.id)?.id == organise.carryingGroup)
    }

    /// The line under the last row drawn of a group that would land after it.
    private var lineBelow: Bool {
        guard case let .slot(slot)? = organise.over, slot.side == .after, let group = organise.group(holding: row.id), group.id == slot.beside else { return false }
        return organise.lastShown(of: SidebarOutline.titleOrder(group.sessions), unfolded: state.isUnfolded) == row.id
    }
    #endif
}

/// A drop target on a heading. Pinned, the loose lists and groups take sessions. Routines do not. A group's heading is also a handle, and takes another
/// group's heading to put it above or below.
struct HeadingDrop: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    let heading: SidebarHeading
    let count: Int
    @State private var targeted = false
    @State private var height: CGFloat = 0
    #if os(macOS)
    @Environment(\.dropSection) private var section
    #endif

    private var droppable: Bool {
        switch heading.kind {
        case .pinned, .started, .ungrouped, .other, .group: true
        case .routines, .routineHeading: false
        }
    }

    func body(content: Content) -> some View {
        if droppable, !(LiveMotion.still && RowDragDrop.liftWaits) {
            #if os(iOS)
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .modifier(GroupHandle(heading: heading, count: count))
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
            #else
            let (height, zone) = (self.height, section)
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { self.height = $0 }
                .modifier(GroupHandle(heading: heading, count: count))
                .opacity(heading.kind == .group && organise.carryingGroup == heading.id ? 0.4 : 1)
                .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "heading:\(heading.id)") { organise.dropOver(on: heading, below: $0.y > height / 2) })
                .sectionRing(organise.ringed == heading.id, top: true, bottom: zone.last == nil)
                .overlay(alignment: .top) { if line(.before) { DropLine() } }
                .overlay(alignment: .bottom) { if line(.after) { DropLine() } }
            #endif
        } else {
            content
        }
    }

    #if os(macOS)
    /// A line above a heading that a group would land before. A group with no rows showing has its line below its heading, where it would land after.
    private func line(_ side: OrderSide) -> Bool {
        guard heading.kind == .group, let group = heading.group, case let .slot(slot)? = organise.over, slot.side == side, slot.beside == group.id else { return false }
        return side == .before || !state.isOpen(group.id) || group.sessions.isEmpty
    }
    #endif
}

/// Makes a group's heading a handle when the group can be ordered among others or moved to another view, as the page does. Not while its name is being edited.
private struct GroupHandle: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading
    let count: Int
    #if os(macOS)
    @State private var width: CGFloat = 0
    #endif

    func body(content: Content) -> some View {
        if heading.kind == .group, let group = heading.group, organise.canGrab(group), organise.naming?.target != .group(group.id) {
            #if os(iOS)
            content.draggable(organise.liftedGroup(group.id))
            #else
            let (name, width, sessions) = (group.name, self.width, count)
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.width = $0 }
                .onDrag { organise.begin(group: group.id) } preview: { DragPreview(title: name, width: width, count: 1, sessions: sessions) }
            #endif
        } else {
            content
        }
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

private struct DropRing: View {
    let corner: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: corner)
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: corner))
            .allowsHitTesting(false)
    }
}
#else
/// The page's `.row-nest`: its words at the row's end, where the time was. The ring is the row's own.
private struct NestHint: View {
    let refused: Bool

    var body: some View {
        Text(refused ? "Can\u{2019}t nest" : "Nest here")
            .font(.geist(0.75 * GhostMetrics.current.rem, relativeTo: .caption))
            .foregroundStyle(refused ? Color.ghost.destructive : Color.ghost.sidebarMuted)
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .background(Color.ghost.sidebarAccent)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .allowsHitTesting(false)
    }
}
#endif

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

#if os(macOS)
/// The page's `.move-strip`, which covers the header while a group is carried and the projects rail is not on screen. The rail's own rows take the drop when it is.
struct MacMoveStrip: View {
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        let targets = organise.carryingGroup == nil ? [] : GroupDragRules.viewTargets(organise.index.projects, view: organise.carriedView)
        if !targets.isEmpty {
            let rem = GhostMetrics.current.rem
            HStack(spacing: 0.375 * rem) {
                Text("Move to")
                    .font(.geist(0.75 * rem, weight: .medium, relativeTo: .caption))
                    .foregroundStyle(Color.ghost.mutedForeground)
                    .padding(.trailing, 0.25 * rem)
                ForEach(targets) { target in chip(target, rem) }
                Spacer(minLength: 0)
            }
            .padding(0.5 * rem)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.ghost.sidebar)
            .clipped()
        }
    }

    private func chip(_ target: ViewTarget, _ rem: CGFloat) -> some View {
        let hot = organise.over == .view(target.project)
        let shape = GhostShape(GhostRadius.md)
        return Text(target.label)
            .font(.geist(0.875 * rem, relativeTo: .body))
            .foregroundStyle(Color.ghost.sidebarForeground)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 0.75 * rem)
            .frame(height: 2.25 * rem)
            .background { if hot { shape.fill(Color.ghost.sidebarAccent) } }
            .overlay {
                if hot { shape.strokeBorder(Color.ghost.ring, lineWidth: 2) } else { shape.strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            }
            .contentShape(shape)
            .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "chip:\(target.id)") { _ in .view(target.project) })
            .accessibilityLabel("Move to \(target.label)")
    }
}
#endif

extension OrganiseModel {
    /// Whether a group's heading can be carried: it can be ordered among several, or moved to another view.
    func canGrab(_ group: SessionGroup) -> Bool {
        GroupDragRules.canGrab(edits: features.groupEdits, count: OrganiseRules.groups(index, view: view).count, targets: GroupDragRules.viewTargets(index.projects, view: SidebarOutline.view(group.project, in: index)).count)
    }

    #if os(iOS)
    /// The payload of a row drag, read when the drag lifts. It notes what is carried so a row under it can say whether it takes a nest.
    func lifted(_ ids: [String]) -> DraggedSessions {
        Task { @MainActor in carrying = ids; carryingGroup = nil; carryingProject = nil; keepDrag() }
        return DraggedSessions(sessions: ids)
    }

    func liftedGroup(_ id: String) -> DraggedSessions {
        Task { @MainActor in carrying = []; carryingGroup = id; carryingProject = nil; keepDrag() }
        return DraggedSessions(sessions: [], group: id)
    }
    #else
    /// The Mac's drag lift, which runs when the drag starts: it sets what is carried before anything can be dropped, and starts the wait for the mouse button.
    func begin(sessions ids: [String]) -> NSItemProvider { begin(carrying: ids, group: nil, project: nil) }
    func begin(group id: String) -> NSItemProvider { begin(carrying: [], group: id, project: nil) }
    func begin(project id: String) -> NSItemProvider { begin(carrying: [], group: nil, project: id) }

    private func begin(carrying ids: [String], group: String?, project: String?) -> NSItemProvider {
        carrying = ids; carryingGroup = group; carryingProject = project; over = nil; overPlace = nil
        keepDrag()
        let data = (try? JSONEncoder().encode(DraggedSessions(sessions: ids, group: group, project: project))) ?? Data()
        let provider = NSItemProvider()
        provider.registerDataRepresentation(for: .json, visibility: .all) { $0(data, nil); return nil }
        return provider
    }
    #endif

    /// What is being carried, or nil when nothing of ours is.
    var carried: DraggedSessions? {
        if let id = carryingGroup { return DraggedSessions(sessions: [], group: id) }
        if let id = carryingProject { return DraggedSessions(sessions: [], project: id) }
        return carrying.isEmpty ? nil : DraggedSessions(sessions: carrying)
    }

    /// The carried sessions and the ones nested under them, which the page dims and gives no drop (`together` in `sessions-list.js`).
    var liftedRows: Set<String> {
        Set(carrying.flatMap { id in [id] + (OrganiseRules.find(index, id)?.children.map(\.id) ?? []) })
    }

    func endDrag() {
        carrying = []; carryingGroup = nil; carryingProject = nil; over = nil; overPlace = nil
        dragWatch?.cancel(); dragWatch = nil
    }

    /// Starts the strip's wait again, which a chip under the finger does by being entered or left. On the Mac it starts the wait for the mouse button instead.
    func keepDrag() {
        dragStamp = UUID()
        #if os(macOS)
        watchDrag()
        #endif
    }

    /// Whether anything is being carried.
    var dragging: Bool { !carrying.isEmpty || carryingGroup != nil || carryingProject != nil }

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

    /// A group dropped where the page's slot rule put it.
    func dropGroup(_ id: String, at slot: DragSlot) {
        let ids = OrganiseRules.groups(index, view: view).map(\.id)
        guard features.groupEdits, ids.contains(id), ids.contains(slot.beside),
              let group = index.groups.first(where: { $0.id == id }), let other = index.groups.first(where: { $0.id == slot.beside }) else { return }
        order(group, dropOn: other, slot.side)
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

    /// Does what a drop of `payload` would do at `target`. Anything else, such as sessions over a slot, does nothing.
    func take(_ payload: DraggedSessions, over target: DragOver) {
        switch (payload.kind, target) {
        case let (.sessions, .nest(id)):
            if let row = OrganiseRules.find(index, id), !payload.sessions.isEmpty { drop(payload.sessions, onRow: row) }
        case let (.sessions, .section(id)):
            if !payload.sessions.isEmpty { drop(payload.sessions, onSection: id) }
        case let (.group, .slot(slot)):
            if let id = payload.group { dropGroup(id, at: slot) }
        case let (.group, .view(project)):
            if let id = payload.group, let group = index.groups.first(where: { $0.id == id }) { move(group, toProject: project) }
        case let (.project, .slot(slot)):
            if let id = payload.project, let project = index.projects.first(where: { $0.id == id }), let other = index.projects.first(where: { $0.id == slot.beside }) {
                order(project, dropOn: other, slot.side)
            }
        default:
            break
        }
    }

    /// Sets what is under the pointer for the place that sees it. A place with nothing under the pointer clears only its own hint.
    func hover(_ target: DragOver?, at place: String) {
        if let target {
            overPlace = place
            if over != target { over = target }
        } else {
            leave(place)
        }
    }

    func leave(_ place: String) {
        guard overPlace == place else { return }
        over = nil
        overPlace = nil
    }

    /// The group that shows a row, among its sessions and the sessions nested under them.
    func group(holding row: String) -> SessionGroup? {
        index.groups.first { group in group.sessions.contains { $0.id == row || $0.children.contains { $0.id == row } } || group.session?.id == row }
    }

    /// The view the carried group is in, so the places it can move to leave that one out.
    var carriedView: String? {
        guard let id = carryingGroup, let group = index.groups.first(where: { $0.id == id }) else { return nil }
        return SidebarOutline.view(group.project, in: index)
    }

    /// The last row a list of sessions draws: the last one, or the last one nested under it while that family is unfolded.
    func lastShown(of rows: [SessionRow], unfolded: (String) -> Bool) -> String? {
        guard let last = rows.last else { return nil }
        return unfolded(last.id) ? (last.children.last?.id ?? last.id) : last.id
    }

    /// Where a carried group would land when the pointer is over `groupID`, at its rows or the `below` half of its heading.
    func slotOver(_ groupID: String, below: Bool) -> DragOver? {
        guard features.groupEdits, let carried = carryingGroup else { return nil }
        let order = OrganiseRules.groups(index, view: view).map(\.id)
        guard order.contains(carried) else { return nil }
        return GroupDragRules.slot(order: order, carried: carried, over: groupID, below: below).map(DragOver.slot)
    }

    /// What a drop on a session row would do. While a group is carried, rows take no sessions, and the group lands after the one the row is in.
    /// Sessions nest in the middle half of a row, as on the page, and its edges drop into the row's `section`, which a routine's rows do not have.
    func dropOver(on row: SessionRow, y: CGFloat, height: CGFloat, section: String?) -> DragOver? {
        if carryingGroup != nil {
            guard let holder = group(holding: row.id) else { return nil }
            return slotOver(holder.id, below: true)
        }
        guard carryingProject == nil, dragging else { return nil }
        // One carried session and the ones under it take no nest. A selection keeps them as targets, so a drop on one says it can't nest.
        let middle = abs(y - height / 2) <= height / 4
        if let parent = OrganiseRules.nestAt(index, carrying, on: row, middle: middle, lifted: carrying.count == 1 ? liftedRows : []) { return .nest(parent) }
        return section.map(DragOver.section)
    }

    /// The section the page rings: the one under the pointer, or for one carried session over a loose list, the list that session would go back to.
    var ringed: String? {
        guard case let .section(id)? = over else { return nil }
        guard carrying.count == 1, OrganiseRules.loose.contains(id), let row = OrganiseRules.find(index, carrying[0]) else { return id }
        return OrganiseRules.looseHome(row) ?? id
    }

    /// What a drop on a heading would do: a carried group takes the page's slot, and sessions go into the section.
    func dropOver(on heading: SidebarHeading, below: Bool) -> DragOver? {
        if carryingProject != nil { return nil }
        if carryingGroup != nil {
            guard heading.kind == .group, let group = heading.group else { return nil }
            return slotOver(group.id, below: below)
        }
        return dragging ? .section(heading.id) : nil
    }

    /// What a drop on a row of the projects rail would do (`id` is nil for Home): a carried group moves there, and a carried project lands beside it.
    func dropOver(rail id: String?, below: Bool) -> DragOver? {
        if carryingGroup != nil {
            return GroupDragRules.viewTargets(index.projects, view: carriedView).contains { $0.project == id } ? .view(id) : nil
        }
        guard features.projectOrder, let carried = carryingProject, let id else { return nil }
        return GroupDragRules.slot(order: index.projects.map(\.id), carried: carried, over: id, below: below).map(DragOver.slot)
    }

    #if os(macOS)
    /// The Mac tells a drag source nothing when its drag ends, so this waits for the mouse button to stay up and then clears every hint.
    func watchDrag() {
        dragWatch?.cancel()
        dragWatch = Task { @MainActor [weak self] in
            var up = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                up = NSEvent.pressedMouseButtons & 1 == 0 ? up + 1 : 0
                if up >= 5 { self?.endDrag(); return }
            }
        }
    }
    #endif
}

#if DEBUG && os(macOS)
extension OrganiseModel {
    /// The shots put the sidebar into a drag without a pointer, on the drag fixture's ids. An unknown state ends the drag.
    func debugDrag(_ state: String) {
        endDrag()
        switch state {
        case "group-slot": carryingGroup = "g1"; over = .slot(DragSlot(side: .after, beside: "g5"))
        case "group-rail": carryingGroup = "g1"; over = .view("p3")
        case "project-slot": carryingProject = "p3"; over = .slot(DragSlot(side: .before, beside: "p1"))
        case "section": carrying = ["rel-2"]; over = .section("g5")
        case "drop-here": carrying = ["rel-2"]; over = .section("started")
        case "nest": carrying = ["rel-2"]; over = .nest("pin-1")
        case "cant-nest": carrying = ["pin-1", "rel-2"]; over = .nest("rel-2")
        default: break
        }
    }
}
#endif
