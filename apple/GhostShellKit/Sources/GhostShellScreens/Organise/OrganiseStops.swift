import GhostShellKit

extension OrganiseModel {
    /// The stops the arrow walk visits, in the order the list draws them: the page's headings, session rows and the quiet rows (idle and scheduled routines).
    /// A folded section, family or routine hides its rows. `headings` has each heading stop's heading, for Enter on it.
    func stops() -> (stops: [WalkStop], headings: [String: SidebarHeading]) {
        guard let state else { return ([], [:]) }
        var out: [WalkStop] = []
        var headings: [String: SidebarHeading] = [:]
        func heading(_ heading: SidebarHeading, section: String?) -> String {
            let stop = WalkStop(kind: .heading, id: heading.id, fold: state.isOpen(heading.id), section: section)
            out.append(stop)
            headings[stop.key] = heading
            return stop.key
        }
        func routines(_ bucket: RoutineBucket, section: String, head: String?) {
            for routine in bucket.routines {
                let earlier = routine.earlier.count
                let open = state.openEarlier.contains(routine.id)
                var latest = WalkStop(kind: .session, id: routine.latest.id, fold: earlier == 0 ? nil : open, routineHead: head, section: section)
                latest.earlier = earlier == 0 ? nil : routine.id
                if open { latest.firstNested = routine.earlier.first.map { WalkStop.key(.session, $0.id) } }
                out.append(latest)
                if open { for run in routine.earlier { out.append(WalkStop(kind: .session, id: run.id, owner: latest.key, routineHead: head, section: section)) } }
            }
            for idle in bucket.idle { out.append(WalkStop(kind: .idle, id: idle.id, routineHead: head, section: section)) }
        }

        let index = self.index
        if SidebarOutline.view(state.project, in: index) == nil, let app, app.routines.features.scheduled {
            let shown = GhostShellKit.ordered(inSidebar(app.routines.scheduled ?? []))
            if !shown.isEmpty {
                let top = heading(SidebarHeading(id: "scheduled", title: "Scheduled", kind: .other), section: nil)
                if state.isOpen("scheduled") { for entry in shown { out.append(WalkStop(kind: .scheduled, id: entry.id, section: top)) } }
            }
        }
        for section in SidebarOutline.sections(index, view: state.project, idleRoutines: state.idleRoutines) {
            let top = heading(SidebarHeading(section), section: nil)
            guard state.isOpen(section.id) else { continue }
            if section.kind == .routines {
                for bucket in section.buckets where bucket.heading == nil { routines(bucket, section: top, head: nil) }
                for bucket in section.buckets where bucket.heading != nil {
                    let head = heading(SidebarHeading(id: bucket.id, title: bucket.heading ?? "", kind: .routineHeading), section: top)
                    if state.isOpen(bucket.id) { routines(bucket, section: top, head: head) }
                }
            } else {
                for row in section.rows {
                    let open = state.isUnfolded(row.id)
                    var parent = WalkStop(kind: .session, id: row.id, fold: row.children.isEmpty ? nil : open, section: top)
                    if open { parent.firstNested = row.children.first.map { WalkStop.key(.session, $0.id) } }
                    out.append(parent)
                    if open { for kid in row.children { out.append(WalkStop(kind: .session, id: kid.id, owner: parent.key, section: top)) } }
                }
            }
        }
        return (out, headings)
    }
}
