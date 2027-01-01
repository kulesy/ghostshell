import GhostShellKit
import SwiftUI

/// The sections of the chosen view, each folding on its heading and keeping that fold in SidebarState.
struct SidebarSections: View {
    @Environment(SidebarState.self) private var state
    @Environment(AppModel.self) private var model
    @Environment(OrganiseModel.self) private var organise
    let sections: [OutlineSection]
    /// Hears where the first heading sits, for a list that fills its space under the sections.
    var top: ((CGFloat) -> Void)?

    var body: some View {
        let scheduled = ScheduledSection.isShown(model, project: state.project)
        ForEach(Array(sections.enumerated()), id: \.element.id) { at, section in
            let open = state.isOpen(section.id)
            let zone = dropSection(section, open: open)
            HeadingRow(heading: SidebarHeading(section), count: section.count, first: at == 0 && !scheduled,
                       afterRow: at == 0 ? scheduled && state.isOpen(ScheduledSection.id) : endsInRow(sections[at - 1]), above: at == 0 ? nil : sections[at - 1].id, top: at == 0 ? top : nil)
                .environment(\.dropSection, zone)
            if open {
                if section.kind == .routines {
                    RoutineBuckets(buckets: section.buckets)
                } else {
                    FamilyRows(rows: section.rows).environment(\.dropSection, zone)
                    if zone.last == DropSection.hintID { DropHint(section: section.id) }
                }
            }
        }
        #if os(iOS)
        // No heading follows the last section to close its ring.
        if let last = sections.last { RingTail(section: last.id).sidebarListRow().selectionDisabled() }
        #endif
    }

    /// Whether an open section's last line is a row rather than its heading or a folded routine name.
    private func endsInRow(_ section: OutlineSection) -> Bool {
        guard state.isOpen(section.id) else { return false }
        guard section.kind == .routines else { return !section.rows.isEmpty }
        let filled = { (bucket: RoutineBucket) in !bucket.routines.isEmpty || !bucket.idle.isEmpty }
        if let named = section.buckets.last(where: { $0.heading != nil }) { return state.isOpen(named.id) && filled(named) }
        return section.buckets.contains(where: filled)
    }

    /// Where the section's strips end, so the ring round it closes on the last one. Routines take no drop, and an empty section shows a hint to drop on while sessions are carried.
    private func dropSection(_ section: OutlineSection, open: Bool) -> DropSection {
        guard section.kind != .routines else { return DropSection() }
        guard open else { return DropSection(id: section.id) }
        if section.rows.isEmpty { return DropSection(id: section.id, last: organise.shownCarrying.isEmpty ? nil : DropSection.hintID) }
        return DropSection(id: section.id, last: organise.lastShown(of: section.rows, unfolded: state.isUnfolded))
    }
}

/// The loose routines first, then one folding sub-heading per name.
private struct RoutineBuckets: View {
    @Environment(SidebarState.self) private var state
    let buckets: [RoutineBucket]

    var body: some View {
        ForEach(buckets.filter { $0.heading == nil }) { Rows(bucket: $0) }
        ForEach(buckets.filter { $0.heading != nil }) { bucket in
            HeadingRow(heading: SidebarHeading(id: bucket.id, title: bucket.heading ?? "", kind: .routineHeading), count: bucket.routines.count + bucket.idle.count)
            // The page sets a named group's routines in under its heading, by about 19pt at either size.
            if state.isOpen(bucket.id) { Rows(bucket: bucket).padding(.leading, 19) }
        }
    }

    private struct Rows: View {
        let bucket: RoutineBucket

        var body: some View {
            ForEach(bucket.routines) { RoutineRows(routine: $0) }
            ForEach(bucket.idle) { IdleRoutineRowSlot(routine: $0) }
        }
    }
}

extension SidebarHeading {
    init(_ section: OutlineSection) {
        let kind: Kind = switch section.kind {
        case .routines: .routines
        case .pinned: .pinned
        case .started: .started
        case .ungrouped: .ungrouped
        case .other: .other
        case .group: .group
        }
        self.init(id: section.id, title: section.title, kind: kind, group: section.group)
    }
}
