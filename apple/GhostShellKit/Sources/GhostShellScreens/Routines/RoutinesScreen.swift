import GhostShellKit
import SwiftUI

/// The Routines page: every routine with its schedule, its next and last run, a switch, Run now and an actions menu.
struct RoutinesScreen: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: RoutineSummary?
    @State private var asked = false
    private let confirmFirst: String?

    /// `confirmDelete` raises the delete question for that routine as the screen opens, which is how the sidebar's Delete reaches it.
    init(confirmDelete: String? = nil) { confirmFirst = confirmDelete }

    private var store: RoutinesStore { model.routines }

    var body: some View {
        Group {
            if let routines = store.routines {
                if routines.isEmpty { empty } else { list(routinesByTitle(routines)) }
            } else if let failure = store.failure {
                ListFailure(text: "Could not load routines: \(failure)") { Task { await store.refresh() } }
            } else {
                LoadingLine(text: "Loading routines")
            }
        }
        #if os(iOS)
        // Before the header, which puts the line under it. Added after, it would sit above.
        .pinnedProblem(pinned)
        #endif
        .pageHeader("Routines", button: store.features.routineEdits ? "New routine" : nil, perform: { model.navigator.show(page: routinePage(nil)) { RoutineFormScreen(id: nil) } })
        .ghostScreen()
        .noteBar()
        #if os(macOS)
        .pinnedProblem(pinned)
        #endif
        .task { await store.refresh() }
        .task(id: store.routines?.count) {
            if let id = confirmFirst, !asked, let r = store.routine(id) { asked = true; deleting = r }
        }
        .alert("Delete routine “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { r in
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Delete routine", role: .destructive) { Task { await store.delete(r) } }
        } message: { r in
            Text(deleteDetail(r))
        }
    }

    /// The server's warning, which a Mac scrolls with the rows once there are any.
    private var pinned: String? { macOr(store.routines?.isEmpty != false, true) ? store.problem : nil }

    private var empty: some View {
        FlatEmpty(title: "No routines yet.", text: store.features.routineEdits
                  ? "A routine runs a prompt on a schedule, such as weekdays at 07:30. GhostShell starts a session for each run."
                  : "Routines are listed here once they are in routines.json in the GhostShell folder.") {
            if store.features.routineEdits {
                Button("New routine") { model.navigator.show(page: routinePage(nil)) { RoutineFormScreen(id: nil) } }.buttonStyle(.ghost(.outline, size: .compact, radius: pageButtonRadius))
            }
        }
    }

    private func list(_ routines: [RoutineSummary]) -> some View {
        GhostRows(items: routines, problem: store.problem) { r in
            RoutineRow(routine: r) { deleting = r }
        }
    }
}

extension View {
    /// Pins the server's warning over the top of a screen's content.
    func pinnedProblem(_ text: String?) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { if let text { ProblemBanner(text: text).pinnedBanner() } }
    }
}

/// The server's warning about a file it cannot read, above a list.
struct ProblemBanner: View {
    let text: String

    var body: some View {
        #if os(macOS)
        let rem = GhostMetrics.current.rem
        HStack(alignment: .top, spacing: 0.5 * rem) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 0.875 * rem)).frame(width: rem, height: rem).padding(.top, 0.125 * rem).accessibilityHidden(true)
            Text(text).font(.geist(0.875 * rem)).rowLine(14).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Color.ghost.warningForeground)
        .padding(.horizontal, 0.75 * rem).padding(.vertical, 0.6 * rem)
        .background(Color.ghost.warningMuted, in: GhostShape(GhostRadius.lg))
        #else
        let shape = GhostShape(GhostRadius.base)
        Text(text)
            .font(.geist(14))
            .foregroundStyle(Color.ghost.warningForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.ghost.warningMuted, in: shape)
            .overlay { shape.strokeBorder(Color.ghost.warning, lineWidth: 1) }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        #endif
    }
}

extension View {
    /// The banner above a screen with no rows to scroll, in the rows' column on the Mac.
    @ViewBuilder func pinnedBanner() -> some View {
        #if os(macOS)
        let rem = GhostMetrics.current.rem
        frame(maxWidth: 46 * rem).padding(.horizontal, rem).padding(.top, 1.25 * rem).frame(maxWidth: .infinity)
        #else
        self
        #endif
    }
}

private struct RoutineRow: View {
    @Environment(AppModel.self) private var model
    let routine: RoutineSummary
    let askDelete: () -> Void
    @State private var busy = false

    private var store: RoutinesStore { model.routines }
    private var editable: Bool { store.features.routineEdits }
    private var scale: CGFloat { GhostMetrics.current.scale }

    var body: some View {
        let r = routine
        // The controls drop under the text when the pane is too narrow for both side by side.
        RowLayout { info } controls: { controls }
        .contextMenu { RoutineMenu(routine: r, withRun: true, askDelete: askDelete) }
        .accessibilityElement(children: .contain)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 3.2 * scale) {
            HStack(spacing: 9.6 * scale) {
                Text(routine.title).font(.geist(16 * scale, weight: .semibold)).foregroundStyle(Color.ghost.foreground).rowLine(16, 1.4).lineLimit(macOr(nil, 1))
                if routine.running { RunningMark() }
            }
            schedule
            times
            alerts
        }
    }

    private var schedule: some View {
        HStack(alignment: macOr(.firstTextBaseline, .center), spacing: 12 * scale) {
            if let words = scheduleWords(routine.cron, jitterSeconds: routine.jitterSeconds) { Text(words).font(.geist(14 * scale)).foregroundStyle(Color.ghost.foreground).rowLine(14) }
            Text(routine.cron).font(.geistMono(12 * scale)).foregroundStyle(Color.ghost.mutedForeground).rowLine(12)
        }
        .lineLimit(2)
    }

    private var times: some View {
        HStack(spacing: 14.4 * scale) {
            Text(routine.enabled ? (routine.next.map { "Next \(fireTime($0))" } ?? "No upcoming run") : "Off")
            if let id = routine.lastSessionId, !id.isEmpty, routine.lastRunAt != nil {
                // The page links only the time.
                Button { model.navigator.openSession(id) } label: { Text("Last run ") + Text(fireTime(routine.lastRunAt)).underline() }
                    .buttonStyle(.plain).phoneField()
            } else {
                Text(routine.lastRunAt == nil ? "Never run" : "Last run \(fireTime(routine.lastRunAt))")
            }
        }
        .ghostMuted(13 * scale).rowLine(13)
    }

    @ViewBuilder private var alerts: some View {
        if let problem = routine.problem, !problem.isEmpty { RowAlert(text: problem) }
        if let retry = routine.retry, routine.enabled {
            RowAlert(text: "\(retryWords(retry)). The last try said: \(routine.lastError ?? "no reason given")", tint: Color.ghost.warningForeground)
        } else if let error = routine.lastError, !error.isEmpty {
            RowAlert(text: "The last run did not start: \(error)")
        }
        if let skipped = routine.skipped { Text(skippedWords(skipped)).ghostMuted(13 * scale).rowLine(13).padding(.top, 2.4 * scale) }
    }

    private var controls: some View {
        HStack(spacing: macOr(8 * scale, 10)) {
            // The page holds the switch and Run now off while either write is in flight (`hold` in routines.js).
            Toggle("Run \(routine.title) on its schedule", isOn: Binding(get: { routine.enabled }, set: { on in
                busy = true
                Task { await store.setEnabled(routine, on, says: false); busy = false }
            }))
            .toggleStyle(.switch).labelsHidden().compactOnMac().tint(Color.ghost.primary).disabled(busy)
            Button("Run now") { busy = true; Task { await store.run(routine); busy = false } }
                .accessibilityLabel("Run \(routine.title) now")
                .disabled(routine.running || busy)
                .buttonStyle(.ghost(.outline, size: .compact, radius: pageButtonRadius))
            if editable {
                Menu {
                    RoutineMenu(routine: routine, withRun: false, askDelete: askDelete)
                } label: {
                    Label("Actions for \(routine.title)", systemImage: "ellipsis").labelStyle(.iconOnly).foregroundStyle(Color.ghost.foreground).phoneIconTouch()
                }
                .menuStyle(.borderlessButton).menuIndicator(macOr(.hidden, .automatic)).fixedSize()
            }
        }
    }
}

struct RunningMark: View {
    var body: some View {
        HStack(spacing: 6.4) {
            ChatLamp(state: "working")
            Text("Running").font(.geist(12 * GhostMetrics.current.scale)).foregroundStyle(Color.ghost.successForeground)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The list leaves out Run now, Pause and Move, which it has as controls or does not offer.
struct RoutineMenu: View {
    @Environment(AppModel.self) private var model
    let routine: RoutineSummary
    var withRun = true
    var askDelete: (() -> Void)?

    var body: some View {
        if withRun {
            Button("Run now", systemImage: "play.circle") { Task { await model.routines.run(routine) } }.disabled(routine.running)
            Button(routine.enabled ? "Pause" : "Resume", systemImage: routine.enabled ? "pause" : "play") { Task { await model.routines.setEnabled(routine, !routine.enabled) } }
            RoutineMoveMenu(routine: routine)
        }
        if model.routines.features.routineEdits {
            Button("Edit", systemImage: "pencil") { model.navigator.show(page: routinePage(routine.id)) { RoutineFormScreen(id: routine.id) } }
            Button("Delete", systemImage: "trash", role: .destructive) {
                if let askDelete { askDelete() } else { model.navigator.show(page: "routines") { RoutinesScreen(confirmDelete: routine.id) } }
            }
        }
    }
}

private struct RoutineMoveMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(OrganiseModel.self) private var organise: OrganiseModel?
    let routine: RoutineSummary

    var body: some View {
        let places = routineMoveTargets(model.index, routine.id)
        if let organise, !places.isEmpty {
            Menu("Move to project", systemImage: "folder") {
                ForEach(places) { place in
                    Toggle(place.label, isOn: Binding(get: { place.current }, set: { _ in if !place.current { organise.move(routine: routine.id, titled: routine.title, to: place) } }))
                }
            }
        }
    }
}
