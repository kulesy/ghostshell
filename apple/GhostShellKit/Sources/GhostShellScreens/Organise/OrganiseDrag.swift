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

#if os(iOS)
struct ProbeDrop: DropDelegate {
    func validateDrop(info: DropInfo) -> Bool { LiveMotion.dragLog?("probe list ask"); return true }
    func dropEntered(info: DropInfo) { LiveMotion.dragLog?("probe list enter \(Int(info.location.y))") }
    func dropExited(info: DropInfo) { LiveMotion.dragLog?("probe list exit") }
    func performDrop(info: DropInfo) -> Bool { LiveMotion.dragLog?("probe list drop \(Int(info.location.y))"); return false }
}
#endif

/// A drop target that asks the model what is under the pointer on each move, so the hint is drawn from the model's state and cleared with it.
struct SidebarDrop: DropDelegate {
    let organise: OrganiseModel
    /// Names this target, so one that is left after another is entered does not clear the other's hint.
    let place: String
    let over: @MainActor (CGPoint) -> DragOver?

    func validateDrop(info: DropInfo) -> Bool {
        let ok = organise.dragging && info.hasItemsConforming(to: [.json])
        LiveMotion.dragLog?("ask \(place) \(ok)")
        return ok
    }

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
        LiveMotion.dragLog?("drop \(place) \(String(describing: target))")
        organise.endDrag()
        guard let target, let payload else { return false }
        organise.take(payload, over: target)
        return true
    }
}

extension View {
    /// The page's `[data-over]`: the sidebar accent behind and a 2pt ring over.
    func dragRing(_ on: Bool, tint: Color = Color.ghost.ring, trailing: CGFloat = 0) -> some View {
        background { if on { GhostShape(GhostRadius.md).fill(Color.ghost.sidebarAccent).padding(.trailing, trailing) } }
            .overlay { if on { GhostShape(GhostRadius.md).strokeBorder(tint, lineWidth: 2).padding(.trailing, trailing).allowsHitTesting(false) } }
    }

    /// The page's ring round a whole section, drawn in pieces: each strip fills with the accent and draws its sides, and the first and last round their corners.
    /// `inset` starts the ring that far down the strip.
    func sectionRing(_ on: Bool, top: Bool = false, bottom: Bool = false, inset: CGFloat = 0) -> some View {
        background { if on { RingPiece(top: top, bottom: bottom, stroked: false).padding(.top, inset) } }
            .overlay { if on { RingPiece(top: top, bottom: bottom, stroked: true).padding(.top, inset) } }
    }
}

/// An iPhone's list rows run to the screen's edge, so what a drag draws on one stops short of it, as the page's does.
@MainActor private var dragInset: CGFloat { GhostMetrics.current.touch ? 8 : 0 }

/// One strip's part of the section ring. The page's rounded box is drawn taller than the strip and clipped to it, so only the first and last strip show a corner.
private struct RingPiece: View {
    let top: Bool
    let bottom: Bool
    let stroked: Bool

    var body: some View {
        let shape = GhostShape(GhostRadius.md)
        let reach: CGFloat = 24
        let touch = GhostMetrics.current.touch
        Color.clear
            .overlay {
                Group { if stroked { shape.strokeBorder(Color.ghost.ring, lineWidth: 2) } else { shape.fill(Color.ghost.sidebarAccent) } }
                    .padding(.top, top ? 0 : -reach).padding(.bottom, bottom ? 0 : -reach)
            }
            .clipped()
            .allowsHitTesting(false)
            // The page's ring stands 4px off each edge of the phone (`public/app.css:773`), and the row starts 8pt in.
            .padding(.leading, touch ? -4 : 0).padding(.trailing, touch ? 4 : 0)
    }
}

/// The end of a phone's section ring, over the gap between the section's last row and the next section's rule.
struct RingTail: View {
    @Environment(OrganiseModel.self) private var organise
    let section: String

    var body: some View {
        Color.clear.frame(height: GhostMetrics.current.rule)
            .sectionRing(organise.ringed == section, bottom: true)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
            // A phone's row height holds the 4pt the page leaves between rows, which its box leaves out.
            .frame(maxWidth: .infinity, minHeight: metrics.touch ? metrics.row - 4 : metrics.row)
            .overlay { GhostShape(GhostRadius.md).strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            .padding(.vertical, metrics.touch ? 2 : 0).padding(.trailing, dragInset)
            .contentShape(Rectangle())
            .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "hint:\(section)") { _ in organise.carrying.isEmpty ? nil : .section(section) })
            .sectionRing(organise.ringed == section, bottom: !metrics.touch)
            .sidebarListRow()
            .selectionDisabled()
    }
}

#if os(macOS)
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
#endif

/// The page's line where a carried group or project would land.
struct DropLine: View {
    var inset: CGFloat = 0

    var body: some View {
        Color.ghost.ring.frame(height: 2).padding(.horizontal, inset).allowsHitTesting(false)
    }
}

#if os(iOS)
/// The parts a faded row leaves at full strength, each with where it sits.
private struct UnfadedParts: PreferenceKey {
    static var defaultValue: [(place: Anchor<CGRect>, view: AnyView)] { [] }
    static func reduce(value: inout [(place: Anchor<CGRect>, view: AnyView)], nextValue: () -> [(place: Anchor<CGRect>, view: AnyView)]) { value += nextValue() }
}
#endif

extension View {
    /// Keeps this part of a carried row at full strength, as the page does: the iPhone hides it in the faded layer, and `redrawingUnfaded` draws it again on top.
    func unfaded(_ on: Bool) -> some View {
        #if os(iOS)
        opacity(on ? 0 : 1).anchorPreference(key: UnfadedParts.self, value: .bounds) { on ? [(place: $0, view: AnyView(self))] : [] }
        #else
        self
        #endif
    }

    #if os(iOS)
    /// Draws the parts `unfaded` took out of a layer over it, each where it was.
    func redrawingUnfaded() -> some View {
        overlayPreferenceValue(UnfadedParts.self) { parts in
            if !parts.isEmpty {
                GeometryReader { proxy in
                    ForEach(parts.indices, id: \.self) { at in
                        let frame = proxy[parts[at].place]
                        parts[at].view.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                    }
                }
            }
        }
    }
    #endif
}

/// A drag source on a session row, and a drop target that nests what is dropped in its middle half. A row in a selection of several drags them all.
struct RowDragDrop: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    @Environment(\.dropSection) private var section
    let row: SessionRow
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        if row.archived {
            content
        } else {
            let nesting = organise.over == .nest(row.id)
            let refused = nesting && organise.refusesNest(on: row)
            let (height, zone) = (self.size.height, section)
            source(content.onGeometryChange(for: CGSize.self) { $0.size } action: { self.size = $0 })
                .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "row:\(row.id)") { target(at: $0, height: height, section: zone.id) })
                .dragRing(nesting, tint: refused ? Color.ghost.destructive : Color.ghost.ring, trailing: dragInset)
                #if os(macOS)
                .opacity(organise.faded(row.id) ? 0.4 : 1)
                .sectionRing(zone.id != nil && organise.ringed == zone.id, bottom: zone.last == row.id)
                .overlay(alignment: .bottom) { if lineBelow { DropLine() } }
                #else
                // The page fades a row as one layer, its ring and hint with it.
                .compositingGroup()
                .opacity(organise.faded(row.id) ? 0.4 : 1)
                .redrawingUnfaded()
                .sectionRing(zone.id != nil && organise.ringed == zone.id)
                #endif
        }
    }

    private func target(at point: CGPoint, height: CGFloat, section: String?) -> DragOver? {
        #if os(iOS)
        // The iPhone takes a carried group on a heading only.
        if organise.carryingGroup != nil { return nil }
        #endif
        return organise.dropOver(on: row, y: point.y, height: height, section: section)
    }

    #if os(iOS)
    @ViewBuilder private func source(_ content: some View) -> some View {
        // A test run sets `still`: while a draggable row's menu is open, iOS 27's test runner waits 60s a step on its lift animation. The Mac has no lift.
        if LiveMotion.still, !LiveMotion.drags {
            content
        } else {
            content.onDrag { organise.begin(sessions: carried) }
        }
    }
    #else
    private func source(_ content: some View) -> some View {
        // The preview is built from these, as it inherits no environment.
        let (title, width, count) = (row.title, size.width, carried.count)
        return content
            .onDrag { organise.begin(sessions: carried) } preview: { DragPreview(title: title, width: width, count: count) }
    }
    #endif

    // Several are carried only when the server takes a write of several, as on the page.
    private var carried: [String] {
        guard organise.features.many, state.selection.count > 1, state.selection.contains(row.id) else { return [row.id] }
        return organise.ordered(state.selection)
    }

    #if os(macOS)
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
    @Environment(\.dropSection) private var section
    let heading: SidebarHeading
    let count: Int
    let ringTop: CGFloat
    @State private var height: CGFloat = 0

    private var droppable: Bool {
        switch heading.kind {
        case .pinned, .started, .ungrouped, .other, .group: true
        case .routines, .routineHeading: false
        }
    }

    func body(content: Content) -> some View {
        if droppable {
            let (height, zone) = (self.height, section)
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { self.height = $0 }
                .modifier(GroupHandle(heading: heading, count: count))
                #if os(macOS)
                .opacity(heading.kind == .group && organise.carryingGroup == heading.id ? 0.4 : 1)
                .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "heading:\(heading.id)") { organise.dropOver(on: heading, below: $0.y > height / 2) })
                #else
                .compositingGroup()
                .opacity(heading.kind == .group && organise.fadedGroup == heading.id ? 0.4 : 1)
                .dropDestination(for: DraggedSessions.self) { _, _ in
                    LiveMotion.dragLog?("probe destination \(heading.id)")
                    return false
                } isTargeted: { LiveMotion.dragLog?("probe targeted \(heading.id) \($0)") }
                .dragRing(organise.takesGroup(beside: heading.group?.id), trailing: dragInset)
                #endif
                .sectionRing(organise.ringed == heading.id, top: true, bottom: !GhostMetrics.current.touch && zone.last == nil, inset: ringTop)
                #if os(macOS)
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
            if LiveMotion.still, !LiveMotion.drags {
                content
            } else {
                content.onDrag { organise.begin(group: group.id) }
            }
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

/// The page's `.row-nest`. The ring is the row's own.
struct NestHint: View {
    let refused: Bool

    var body: some View {
        Text(refused ? "Can't nest" : "Nest here")
            .font(.geist(0.75 * GhostMetrics.current.rem, relativeTo: .caption))
            .foregroundStyle(refused ? Color.ghost.destructive : Color.ghost.sidebarMuted)
            .lineLimit(1)
    }
}

/// The page's Move strip: while a group's heading is carried, these chips stand where the header is, one for each view the group can move to.
struct MoveStrip: View {
    @Environment(OrganiseModel.self) private var organise
    @State private var over: String?

    var body: some View {
        if !organise.dragHidden, let id = organise.carryingGroup, let group = organise.index.groups.first(where: { $0.id == id }),
           case let moves = OrganiseRules.moveTargets(organise.index.projects, group), !moves.isEmpty {
            HStack(spacing: 10) {
                Text("Move to").font(.geist(12, weight: .medium, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(moves) { move in
                            let name = move.label.replacingOccurrences(of: "Move to ", with: "")
                            MoveChip(name: name, hot: over == (move.project ?? ""))
                                .dropDestination(for: DraggedSessions.self) { items, _ in
                                    LiveMotion.dragLog?("drop chip \(name)")
                                    organise.endDrag()
                                    guard items.contains(where: { $0.group == group.id }) else { return false }
                                    organise.move(group, toProject: move.project)
                                    return true
                                } isTargeted: { if $0 { over = move.project ?? ""; organise.dragMet = true } else if over == (move.project ?? "") { over = nil }; organise.keepDrag() }
                                .accessibilityLabel(move.label)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            // The page's strip fills the 3.25rem `.list-head` it covers.
            .frame(maxWidth: .infinity, minHeight: 3.25 * GhostMetrics.current.rem, alignment: .leading)
            .background(Color.ghost.sidebar)
            // A drag that ends away from every chip sends no word, so the strip goes after a quiet spell. One still going brings it back over a heading.
            .task(id: organise.dragStamp) {
                try? await Task.sleep(for: .seconds(8))
                // A finger held still over a heading keeps its hints, the group's fade among them.
                if !Task.isCancelled, organise.over == nil { organise.dragHidden = true }
            }
        }
    }
}

/// The page's `.move-chip`: a dashed outline, which fills and takes the ring while the group is over it.
private struct MoveChip: View {
    let name: String
    let hot: Bool

    var body: some View {
        let metrics = GhostMetrics.current
        let rem = metrics.rem
        let shape = GhostShape(GhostRadius.md)
        Text(name)
            .font(.geist(0.875 * rem, relativeTo: .body))
            .foregroundStyle(Color.ghost.sidebarForeground)
            .lineLimit(1)
            .truncationMode(.tail)
            // The page's 1px border adds to its padding.
            .padding(.horizontal, 0.75 * rem + (metrics.touch ? 1 : 0))
            .frame(minHeight: 2.25 * rem)
            .background { if hot { shape.fill(Color.ghost.sidebarAccent) } }
            .overlay {
                if hot { shape.strokeBorder(Color.ghost.ring, lineWidth: 2) } else { shape.strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            }
            .contentShape(shape)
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
                ForEach(targets) { target in chip(target) }
                Spacer(minLength: 0)
            }
            .padding(0.5 * rem)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.ghost.sidebar)
            .clipped()
        }
    }

    private func chip(_ target: ViewTarget) -> some View {
        MoveChip(name: target.label, hot: organise.over == .view(target.project))
            .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "chip:\(target.id)") { _ in .view(target.project) })
            .accessibilityLabel("Move to \(target.label)")
    }
}
#endif

#if os(iOS)
/// The system lets go of a drag's provider when the drag is over, dropped or not, and sends no other word of that end.
final class DragProvider: NSItemProvider, @unchecked Sendable {
    var onEnd: (@Sendable () -> Void)?
    deinit { onEnd?() }
}
#endif

extension OrganiseModel {
    /// Whether a group's heading can be carried: it can be ordered among several, or moved to another view.
    func canGrab(_ group: SessionGroup) -> Bool {
        GroupDragRules.canGrab(edits: features.groupEdits, count: OrganiseRules.groups(index, view: view).count, targets: GroupDragRules.viewTargets(index.projects, view: SidebarOutline.view(group.project, in: index)).count)
    }

    /// The drag's lift, which runs when the drag starts: it sets what is carried before anything can be dropped. The Mac also starts the wait for the mouse button.
    func begin(sessions ids: [String]) -> NSItemProvider { begin(carrying: ids, group: nil, project: nil) }
    func begin(group id: String) -> NSItemProvider { begin(carrying: [], group: id, project: nil) }
    func begin(project id: String) -> NSItemProvider { begin(carrying: [], group: nil, project: id) }

    private func begin(carrying ids: [String], group: String?, project: String?) -> NSItemProvider {
        #if os(iOS)
        // iOS calls this again mid-drag and at release for rows under the finger, which must not replace what is carried (https://github.com/kulesy/ghostshell/issues/593).
        if liveDrag != nil, let carried {
            LiveMotion.dragLog?("again \(group ?? ids.joined(separator: ","))")
            return offer(carried, on: NSItemProvider())
        }
        #endif
        LiveMotion.dragLog?("lift \(group ?? ids.joined(separator: ","))")
        carrying = ids; carryingGroup = group; carryingProject = project; over = nil; overPlace = nil
        #if os(iOS)
        // A long press that only opens a row's menu lifts it too.
        dragHidden = !ids.isEmpty
        dragMet = false
        #else
        dragHidden = false
        dragMet = true
        #endif
        keepDrag()
        #if os(iOS)
        dragToken += 1
        let provider = DragProvider()
        provider.onEnd = { [weak self, token = dragToken] in Task { @MainActor [weak self] in self?.letGo(token) } }
        liveDrag = provider
        #else
        let provider = NSItemProvider()
        #endif
        return offer(DraggedSessions(sessions: ids, group: group, project: project), on: provider)
    }

    private func offer(_ payload: DraggedSessions, on provider: NSItemProvider) -> NSItemProvider {
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        provider.registerDataRepresentation(for: .json, visibility: .all) { $0(data, nil); return nil }
        return provider
    }

    #if os(iOS)
    private func letGo(_ token: Int) {
        LiveMotion.dragLog?("let go \(token == dragToken)")
        if token == dragToken { endDrag() }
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

    /// The lifted rows to dim, which are none while an iPhone hides the drag's hints.
    var fadedRows: Set<String> { dragHidden ? [] : liftedRows }

    /// Whether the drag's hints are up: it has reached a target, and no quiet spell has hidden them.
    var hintsShown: Bool { dragging && !dragHidden && dragMet }

    /// The carried group, whose heading and rows dim, or nil while its hints are down.
    var fadedGroup: String? { hintsShown ? carryingGroup : nil }

    /// The carried project, whose rail row dims, or nil while its hints are down.
    var fadedProject: String? { hintsShown ? carryingProject : nil }

    /// Carried sessions dim with the ones nested under them, and a carried group over all of its rows, as the page does.
    func faded(_ row: String) -> Bool {
        fadedRows.contains(row) || (fadedGroup != nil && group(holding: row)?.id == fadedGroup)
    }

    /// The page hides its rows' menu buttons during a drag. Only the iPhone does, so the Mac's stay.
    var hidesRowButtons: Bool {
        #if os(iOS)
        hintsShown
        #else
        false
        #endif
    }

    func endDrag() {
        LiveMotion.dragLog?("end")
        carrying = []; carryingGroup = nil; carryingProject = nil; over = nil; overPlace = nil; dragHidden = false; dragMet = false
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
            dragHidden = false
            if !dragMet { dragMet = true }
            overPlace = place
            if over != target { over = target; LiveMotion.dragLog?("over \(place) \(target)") }
        } else {
            leave(place)
        }
    }

    func leave(_ place: String) {
        guard overPlace == place else { return }
        LiveMotion.dragLog?("left \(place)")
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

    /// Whether a drag's ring covers the rule above a section: the ring is on the section, on its heading, or on the section right above it (`public/app.css:783`).
    func coversRule(of id: String, after above: String?) -> Bool {
        if takesGroup(beside: id) { return true }
        guard let ringed else { return false }
        return ringed == id || ringed == above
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

    /// The iPhone's drop on a heading. A carried group goes to the half of another group's heading it is let go on, without the Mac's slot rule.
    func touchOver(on heading: SidebarHeading, below: Bool) -> DragOver? {
        guard let carried = carryingGroup else { return dropOver(on: heading, below: below) }
        guard let group = heading.group, group.id != carried else { return nil }
        return .slot(DragSlot(side: below ? .after : .before, beside: group.id))
    }

    /// What a drop on a row of the projects rail would do (`id` is nil for Home): a carried group moves there, and a carried project lands beside it.
    func dropOver(rail id: String?, below: Bool) -> DragOver? {
        if carryingGroup != nil {
            return GroupDragRules.viewTargets(index.projects, view: carriedView).contains { $0.project == id } ? .view(id) : nil
        }
        guard features.projectOrder, let carried = carryingProject, let id else { return nil }
        return GroupDragRules.slot(order: index.projects.map(\.id), carried: carried, over: id, below: below).map(DragOver.slot)
    }

    /// The iPhone's drop on a rail row. A carried project goes to the half of another project's row it is let go on, as a group does on a heading.
    func touchOver(rail id: String?, below: Bool) -> DragOver? {
        guard features.projectOrder, let carried = carryingProject, let id, id != carried else { return nil }
        return .slot(DragSlot(side: below ? .after : .before, beside: id))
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

#if DEBUG
extension OrganiseModel {
    /// The shots put the sidebar into a drag without a pointer or a finger, on the drag fixture's ids. An unknown state ends the drag.
    func debugDrag(_ state: String) {
        endDrag()
        // A staged drag stands for one that has met its target.
        dragMet = true
        switch state {
        case "group-slot": carryingGroup = "g1"; over = .slot(DragSlot(side: .after, beside: "g5"))
        case "group-rail": carryingGroup = "g1"; over = .view("p3")
        case "project-slot": carryingProject = "p3"; over = .slot(DragSlot(side: .before, beside: "p1"))
        // The staged project let go there, through the write a real drop makes.
        case "project-drop": take(DraggedSessions(sessions: [], project: "p3"), over: .slot(DragSlot(side: .before, beside: "p1")))
        case "section": carrying = ["fam"]; over = .section("g5")
        case "drop-here": carrying = ["rel-2"]; over = .section("started")
        case "nest": carrying = ["rel-2"]; over = .nest("pin-1")
        case "cant-nest": carrying = ["pin-1", "rel-2"]; over = .nest("rel-2")
        default: break
        }
    }
}
#endif
