import GhostShellKit
import SwiftUI

/// The Scheduled sessions page: one-off sessions that start at a time, soonest first, then the ones that are done.
struct ScheduledScreen: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: ScheduledSummary?
    @State private var asked = false
    private let confirmFirst: String?

    /// `confirmDelete` raises the delete question for that session as the screen opens, which is how the sidebar's Delete reaches it.
    init(confirmDelete: String? = nil) { confirmFirst = confirmDelete }

    private var store: RoutinesStore { model.routines }

    var body: some View {
        Group {
            if !store.features.scheduled && store.routines != nil {
                ListFailure(text: "This GhostShell does not have scheduled sessions.", ruled: false)
            } else if let list = store.scheduled {
                if list.isEmpty { empty } else { rows(ordered(list)) }
            } else if let failure = store.scheduledFailure {
                ListFailure(text: "Could not load scheduled sessions: \(failure)") { Task { await store.refresh() } }
            } else {
                LoadingLine(text: "Loading scheduled sessions")
            }
        }
        .pageHeader("Scheduled sessions", button: store.features.scheduled ? "Schedule a session" : nil, perform: { model.navigator.show(page: scheduledPage(nil)) { ScheduledFormScreen(id: nil) } })
        .ghostScreen()
        #if os(iOS)
        .toolbar {
            if store.features.scheduled {
                ToolbarItem {
                    Button { model.navigator.show(page: scheduledPage(nil)) { ScheduledFormScreen(id: nil) } } label: {
                        Image(systemName: "plus").phoneIconTouch().accessibilityLabel("Schedule a session")
                    }
                    .help("Schedule a session")
                }
            }
        }
        #endif
        .noteBar()
        .safeAreaInset(edge: .top, spacing: 0) {
            if let problem = store.scheduledProblem, macOr(store.scheduled?.isEmpty != false, true) { ProblemBanner(text: problem).pinnedBanner() }
        }
        .task { await store.refresh() }
        .task(id: store.scheduled?.count) {
            if let id = confirmFirst, !asked, let s = store.scheduled?.first(where: { $0.id == id }) { asked = true; deleting = s }
        }
        .alert("Delete scheduled session “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { s in
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Delete scheduled session", role: .destructive) { Task { await store.delete(s) } }
        } message: { s in
            Text(deleteDetail(s))
        }
    }

    private var empty: some View {
        FlatEmpty(title: "No scheduled sessions.",
                  text: "A scheduled session starts once, at the date and time you pick, with the prompt you give it. For something that repeats, use a routine.") {
            Button("Schedule a session") { model.navigator.show(page: scheduledPage(nil)) { ScheduledFormScreen(id: nil) } }.buttonStyle(.ghost(.outline, size: .compact, radius: pageButtonRadius))
        }
    }

    private func rows(_ list: [ScheduledSummary]) -> some View {
        GhostRows(items: list, problem: store.scheduledProblem) { s in
            ScheduledRow(entry: s) { deleting = s }
        }
    }
}

private struct ScheduledRow: View {
    @Environment(AppModel.self) private var model
    let entry: ScheduledSummary
    let askDelete: () -> Void
    @State private var busy = false
    private var scale: CGFloat { GhostMetrics.current.scale }
    private var statusSize: CGFloat { macOr(14 * scale, ghostBodySize) }

    var body: some View {
        let s = entry
        RowLayout { info } controls: { controls }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .contextMenu { ScheduledMenu(entry: s, askDelete: askDelete) }
        .accessibilityElement(children: .contain)
    }

    private var info: some View {
        let s = entry
        return VStack(alignment: .leading, spacing: 3.2 * scale) {
            Text(s.title).font(.geist(16 * scale, weight: .semibold)).foregroundStyle(Color.ghost.foreground).rowLine(16, 1.4).lineLimit(macOr(nil, 1))
            status
            place
            if let problem = s.problem, !problem.isEmpty { RowAlert(text: problem) }
            if let retry = s.retry, s.status == "pending" {
                RowAlert(text: "\(retryWords(retry)). The last try said: \(s.lastError ?? "no reason given")", tint: Color.ghost.warningForeground)
            } else if let error = s.lastError, !error.isEmpty, s.status == "skipped" || s.status == "started" {
                RowAlert(text: error)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: macOr(8 * scale, 10)) {
            if entry.isPending {
                Button("Start now") { busy = true; Task { await model.routines.startNow(entry); busy = false } }.disabled(entry.running || busy).buttonStyle(.ghost(.outline, size: .compact, radius: pageButtonRadius))
            }
            Menu {
                ScheduledMenu(entry: entry, askDelete: askDelete)
            } label: {
                Label("Actions for \(entry.title)", systemImage: "ellipsis").labelStyle(.iconOnly).foregroundStyle(Color.ghost.foreground).phoneIconTouch()
            }
            .menuStyle(.borderlessButton).menuIndicator(macOr(.hidden, .automatic)).fixedSize()
        }
    }

    @ViewBuilder private var status: some View {
        if entry.status == "started", let id = entry.sessionId, !id.isEmpty {
            // The page links only the time.
            Button { model.navigator.openSession(id) } label: { Text("Started ") + Text(fireTime(entry.startedAt)).underline() }
                .buttonStyle(.plain).font(.geist(statusSize)).foregroundStyle(Color.ghost.foreground).rowLine(14).phoneField()
        } else {
            let when = ["pending", "cancelled", "skipped"].contains(entry.status) ? fireTime(entry.at) : ""
            HStack(spacing: 12 * scale) {
                Text(statusWords(entry))
                if !when.isEmpty { Text(when) }
            }
            .font(.geist(statusSize)).foregroundStyle(Color.ghost.foreground).rowLine(14)
        }
    }

    private var place: some View {
        let group = entry.group.map { _ in entry.groupName.map { "Group \($0)" } ?? "A group that has been deleted" } ?? "Home"
        return HStack(spacing: 14.4 * scale) {
            Text(entry.cwd).lineLimit(1).truncationMode(.middle)
            Text(group).layoutPriority(1)
        }
        .ghostMuted(13 * scale).rowLine(13)
    }
}

/// Start now, Edit and Cancel for a pending session, then Delete for any, in the page's order.
struct ScheduledMenu: View {
    @Environment(AppModel.self) private var model
    let entry: ScheduledSummary
    var askDelete: (() -> Void)?

    var body: some View {
        let can = takes(entry)
        if can.start { Button("Start now", systemImage: "play.circle") { Task { await model.routines.startNow(entry) } }.disabled(entry.running) }
        if can.edit { Button("Edit", systemImage: "pencil") { model.navigator.show(page: scheduledPage(entry.id)) { ScheduledFormScreen(id: entry.id) } } }
        if can.cancel { Button("Cancel", systemImage: "xmark") { Task { await model.routines.cancel(entry) } }.disabled(entry.running) }
        Button("Delete", systemImage: "trash", role: .destructive) {
            if let askDelete { askDelete() } else { model.navigator.show(page: "scheduled") { ScheduledScreen(confirmDelete: entry.id) } }
        }
    }
}
