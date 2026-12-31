import GhostShellKit
import SwiftUI

struct RoutineHeadingTool: View {
    @Environment(AppModel.self) private var model
    let heading: SidebarHeading

    var body: some View {
        if heading.kind == .routines {
            tool("Manage routines", icon: "calendar.badge.clock", current: isRoutinesPage(model.navigator.page)) { model.navigator.show(page: "routines") { RoutinesScreen() } }
        } else if heading.id == "scheduled" {
            tool("Manage scheduled sessions", icon: "calendar.badge.plus", current: isScheduledPage(model.navigator.page)) { model.navigator.show(page: "scheduled") { ScheduledScreen() } }
        }
    }

    private func tool(_ label: String, icon: String, current shown: Bool, action: @escaping () -> Void) -> some View {
        let current = macOr(shown, false)
        let size = GhostMetrics.current.button
        return Button(action: action) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(current ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted)
                .frame(width: size.width, height: size.height).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct RoutineRowMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(OrganiseModel.self) private var organise: OrganiseModel?
    let row: SessionRow

    var body: some View {
        // A row inside a selection of several gets only the selection's menu.
        if organise?.selection(with: row) == nil, !row.archived, let id = row.routine, !id.isEmpty, model.index?.routines.contains(where: { $0.latest?.id == row.id }) == true, let routine = model.routines.routine(id) {
            RoutineMenu(routine: routine, withRun: true, askDelete: nil)
            Divider()
        }
    }
}

/// The Scheduled section at the top of Home: pending and skipped sessions, soonest first. Hidden when there are none.
struct ScheduledSection: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    static let id = "scheduled"

    /// Home draws the Routines heading with the page's rule when this section sits above it.
    static func isShown(_ model: AppModel, project: String?) -> Bool {
        guard let index = model.index, SidebarOutline.view(project, in: index) == nil else { return false }
        return model.routines.features.scheduled && !inSidebar(model.routines.scheduled ?? []).isEmpty
    }

    var body: some View {
        let shown = ordered(inSidebar(model.routines.scheduled ?? []))
        if model.routines.features.scheduled, !shown.isEmpty {
            HeadingRow(heading: SidebarHeading(id: Self.id, title: "Scheduled", kind: .other), count: shown.count, first: true)
            if state.isOpen(Self.id) { ForEach(shown) { ScheduledSidebarRow(entry: $0) } }
        }
    }
}

private struct ScheduledSidebarRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    let entry: ScheduledSummary

    var body: some View {
        let note = noteOf(entry), ringed = state.ring == WalkStop.key(.scheduled, entry.id)
        HStack(spacing: 0) {
            Button {
                let id = entry.id
                if entry.isPending { model.navigator.show(page: scheduledPage(id)) { ScheduledFormScreen(id: id) } } else { model.navigator.show(page: "scheduled") { ScheduledScreen() } }
            } label: {
                QuietRow(title: entry.title, line: note.text, tint: note.tone == .problem ? (GhostMetrics.current.touch ? .red : Color.ghost.destructive) : note.tone == .warning ? Color.ghost.warningForeground : nil, ringed: ringed)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.title), \(note.text)")
            .help("\(entry.title): \(note.text)")
            if GhostMetrics.current.touch { QuietRowMore(name: entry.title) { ScheduledMenu(entry: entry) } }
        }
        .contextMenu { ScheduledMenu(entry: entry) }
        .sidebarListRow(ringed: ringed).selectionDisabled()
    }
}

/// Hands the sidebar the routines to draw as idle rows. It sets every routine and the outline drops the ones that have runs.
struct RoutineIdleWatch: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state

    func body(content: Content) -> some View {
        let idle = (model.routines.routines ?? []).map { IdleRoutine(id: $0.id, title: $0.title, heading: $0.heading) }
        content.onChange(of: idle, initial: true) { _, latest in state.idleRoutines = latest }
    }
}

/// A routine that has not run, as a plain button. It is not tagged, so choosing it never opens a session.
struct IdleRoutineRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    let routine: IdleRoutine

    var body: some View {
        if let full = model.routines.routine(routine.id) {
            let words = idleWords(full), ringed = state.ring == WalkStop.key(.idle, routine.id)
            HStack(spacing: 0) {
                Button {
                    let id = full.id
                    if model.routines.features.routineEdits { model.navigator.show(page: routinePage(id)) { RoutineFormScreen(id: id) } } else { model.navigator.show(page: "routines") { RoutinesScreen() } }
                } label: {
                    QuietRow(title: full.title, line: words, tint: nil, selected: macOr(model.navigator.page == routinePage(full.id), false), ringed: ringed)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(full.title), \(words)")
                .help("\(full.title): \(words)")
                if GhostMetrics.current.touch { QuietRowMore(name: full.title) { RoutineMenu(routine: full, withRun: true, askDelete: nil) } }
            }
            .contextMenu { RoutineMenu(routine: full, withRun: true, askDelete: nil) }
            .sidebarListRow(ringed: ringed).selectionDisabled()
        }
    }
}

/// A phone has no hover, so the more button shows on every row.
private struct QuietRowMore<Items: View>: View {
    @Environment(OrganiseModel.self) private var organise: OrganiseModel?
    let name: String
    @ViewBuilder let items: () -> Items

    var body: some View {
        let size = GhostMetrics.current.button
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted).frame(width: size.width, height: size.height).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.borderless)
        .accessibilityLabel("Actions for \(name)")
        .opacity(organise?.hidesRowButtons == true ? 0 : 1)
    }
}

/// A title with a quiet line under it, aligned with the session rows.
private struct QuietRow: View {
    let title: String
    let line: String
    let tint: Color?
    var selected = false
    var ringed = false
    @State private var hovered = false

    var body: some View {
        let metrics = GhostMetrics.current
        let lit = selected || hovered
        let note = Text(line).font(.geist(metrics.touch ? 12 : 11.25, relativeTo: .caption)).foregroundStyle(tint ?? Color.ghost.sidebarMuted).lineLimit(1)
        // The page puts a pointer's line on the title's row, at the right.
        Group {
            if metrics.touch {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.geist(metrics.rowFont, relativeTo: .body)).foregroundStyle(Color.ghost.sidebarForeground).lineLimit(1)
                    note
                }
            } else {
                HStack(spacing: 8) {
                    Text(title).font(.geist(metrics.rowFont, relativeTo: .body)).foregroundStyle(lit ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted).lineLimit(1)
                    Spacer(minLength: 4)
                    // The page cuts the title and keeps the line in full (`.row-title` has min-width 0, `.row-nest` none).
                    note.layoutPriority(1)
                }
            }
        }
        .padding(.leading, metrics.inset)
        // A pointer's line ends where the session rows' notes do, clear of the ⋯ button's place.
        .padding(.trailing, metrics.touch ? 0 : metrics.button.width + 2 * metrics.gap)
        .frame(maxWidth: .infinity, minHeight: metrics.touch ? 48 : metrics.row - 2, alignment: .leading)
        .sidebarBox(lit, ringed: ringed)
        .padding(.vertical, metrics.touch ? 0 : 1)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
    }
}
