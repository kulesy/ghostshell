#if os(iOS)
import GhostShellKit
import SwiftUI

/// What the dialog keeps while it is open: the words, the chip, the archived sessions it read, the ones swiped away and the pull requests the server has read.
/// The dialog is made afresh for each opening, so what was typed last time is gone, as on the page.
@Observable @MainActor
final class SearchModel {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var problem: Bool
    }

    var query = ""
    var chip = SearchChip.all
    private(set) var archived: [SessionRow] = []
    private(set) var gone: Set<String> = []
    private(set) var pulls = PullLinks()
    private(set) var toast: Toast?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    /// Reads the archive once, and the pull requests until the server says it has read them all, as the page does. Cancelling it stops both.
    func load(_ client: GhostShellClient?) async {
        guard let client else { return }
        async let list: Void = readArchive(client)
        async let links: Void = readPulls(client)
        _ = await (list, links)
    }

    private func readArchive(_ client: GhostShellClient) async {
        archived = (try? await client.archivedSessions()) ?? []
    }

    private func readPulls(_ client: GhostShellClient) async {
        while !Task.isCancelled {
            if let read = try? await client.pullLinks() {
                pulls = read
                if !read.reading { return }
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    /// Takes the session out of the list at once and asks the server to unarchive it. A refusal puts it back and says why.
    func unarchive(_ row: SessionRow, client: GhostShellClient?, refresh: @escaping () async -> Void) async {
        guard gone.insert(row.id).inserted else { return }
        do {
            guard let client else { throw GhostShellError.unreachable }
            let reply = try await client.archiveSession(row.id, archived: false)
            say("Unarchived \u{201C}\(row.title.isEmpty ? SidebarOutline.untitled : row.title)\u{201D}\(OrganiseRules.withSubs(reply.subs)).")
            await refresh()
        } catch {
            gone.remove(row.id)
            say(error.localizedDescription, problem: true)
        }
    }

    private func say(_ text: String, problem: Bool = false) {
        let fresh = Toast(text: text, problem: problem)
        toast = fresh
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, self?.toast == fresh { self?.toast = nil }
        }
    }
}

/// The page's search dialog at phone width: a card near the top over a dimmed page, with the field, the chips and what they find.
struct SearchDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @State private var search = SearchModel()
    @FocusState private var focused: Bool
    private let metrics = GhostMetrics.current

    private func close() { state.searchOpen = false }

    private var sections: [SearchSection] {
        guard let index = model.index else { return [] }
        let kept = search.archived.filter { !search.gone.contains($0.id) }
        let scheduled = model.routines.features.scheduled ? model.routines.scheduled ?? [] : []
        return SearchRules.sections(search.chip, index: index, archived: kept, query: search.query, scheduled: scheduled, links: search.pulls.links, idleRoutines: state.idleRoutines)
            .filter { !$0.items.isEmpty }
    }

    var body: some View {
        let sections = sections
        GeometryReader { geo in
            let screen = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let top = max(screen * 0.12 - geo.safeAreaInsets.top, 16)
            let room = max(120, min(300, geo.size.height - top - 48 - 52 - 16))
            ZStack(alignment: .top) {
                Color.black.opacity(0.5).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                card(sections, room: room)
                    .padding(.horizontal, 16)
                    .padding(.top, top)
                if let toast = search.toast {
                    ToastLine(toast: toast).padding(.horizontal, 16).padding(.bottom, 16).frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: search.toast)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .task { await search.load(model.client) }
        .onAppear { focused = true }
    }

    private func card(_ sections: [SearchSection], room: CGFloat) -> some View {
        VStack(spacing: 0) {
            field
            chips
            results(sections, room: room)
        }
        .frame(maxWidth: .infinity)
        .background(Color.ghost.popover)
        .clipShape(RoundedRectangle(cornerRadius: metrics.md))
        .padding(1)
        .background(Color.ghost.background, in: RoundedRectangle(cornerRadius: metrics.lg))
        .overlay(RoundedRectangle(cornerRadius: metrics.lg).strokeBorder(Color.ghost.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    private var field: some View {
        @Bindable var search = search
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ghost.mutedForeground).opacity(0.7).accessibilityHidden(true)
            TextField("", text: $search.query, prompt: Text("Search").foregroundStyle(Color.ghost.mutedForeground))
                .textFieldStyle(.plain)
                .font(.geist(16, relativeTo: .body))
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel("Search")
                .onSubmit { if let first = sections.first?.items.first { open(first) } }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ghost.mutedForeground).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close search")
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .frame(height: 48)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(SearchChip.allCases) { chip in
                    let picked = search.chip == chip
                    Button {
                        search.chip = chip
                        focused = true
                    } label: {
                        Text(chip.title).font(.geist(14, weight: .medium, relativeTo: .subheadline))
                            .foregroundStyle(picked ? Color.ghost.accentForeground : Color.ghost.mutedForeground)
                            .padding(.horizontal, 4)
                            .frame(minHeight: 32)
                            .background(picked ? Color.ghost.accent : .clear, in: RoundedRectangle(cornerRadius: metrics.md))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(chip.title)
                    .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(.top, 8).padding(.bottom, 9.6)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
    }

    // The card fits its content, as the page's does, and scrolls only past `room`.
    private func results(_ sections: [SearchSection], room: CGFloat) -> some View {
        HuggingScroll(maxHeight: room) { list(sections) }
            .scrollDismissesKeyboard(.interactively)
    }

    private func list(_ sections: [SearchSection]) -> some View {
        VStack(spacing: 0) {
            if sections.isEmpty {
                Text(model.index == nil ? "Loading sessions" : SearchRules.emptyText(search.chip, query: search.query, reading: search.pulls.reading))
                    .font(.geist(14, relativeTo: .body)).multilineTextAlignment(.center).foregroundStyle(Color.ghost.foreground)
                    .frame(maxWidth: .infinity).padding(.vertical, 24).padding(.horizontal, 16)
            }
            ForEach(Array(sections.enumerated()), id: \.element.id) { at, section in
                VStack(spacing: 0) {
                    Text(section.title).font(.geist(12, weight: .medium, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
                        .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                    ForEach(section.items) { item in hit(item, selected: at == 0 && item.id == section.items.first?.id) }
                }
                .padding(.horizontal, 8).padding(.top, at == 0 ? 4 : 0).padding(.bottom, 4)
            }
        }
    }

    // The first hit is the one Return opens, so it carries the page's selected look.
    @ViewBuilder private func hit(_ item: SearchItem, selected: Bool) -> some View {
        if case .session(let found) = item.content, found.row.archived {
            SwipeToTake(onTake: { unarchive(found.row) }) { SearchHit(item: item, selected: selected) { open(item) } }
                .accessibilityAction(named: "Unarchive") { unarchive(found.row) }
        } else {
            SearchHit(item: item, selected: selected) { open(item) }
        }
    }

    private func unarchive(_ row: SessionRow) {
        Task { await search.unarchive(row, client: model.client) { await model.refreshIndex() } }
    }

    /// A project or group shows its view and closes the search. A session opens its chat, which marks its row chosen, and the list shows where it lives.
    private func open(_ item: SearchItem) {
        close()
        switch item.content {
        case .view(let view): state.project = view.id
        case .group(let group):
            state.project = group.view
            state.setOpen(group.id, true)
            state.revealing = group.id
        case .session(let found): model.navigator.openSession(found.row.id)
        case .action(let action): perform(action.target)
        }
    }

    private func perform(_ target: SearchTarget) {
        switch target {
        case .newSession: model.navigator.show { NewSessionScreen(group: model.newSessionGroup()) }
        case .newSessionInHome: model.navigator.show { NewSessionScreen(group: nil) }
        case .routines: model.navigator.show(page: "routines") { RoutinesScreen() }
        case .scheduled: model.navigator.show(page: "scheduled") { ScheduledScreen() }
        case .scheduledNew: model.navigator.show { ScheduledFormScreen(id: nil) }
        case .scheduledForm(let id): model.navigator.show { ScheduledFormScreen(id: id) }
        }
    }
}

/// One result: a 44pt row that fills the card's width, with the second line of a view or group under its name.
private struct SearchHit: View {
    let item: SearchItem
    var selected = false
    let open: () -> Void
    private let metrics = GhostMetrics.current

    var body: some View {
        Button(action: open) {
            content.padding(.horizontal, 8).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Color.ghost.accent : Color.ghost.popover, in: RoundedRectangle(cornerRadius: metrics.sm))
                .overlay { if selected { RoundedRectangle(cornerRadius: metrics.sm).strokeBorder(Color.ghost.border, lineWidth: 1) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(HitPress(radius: metrics.sm))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var content: some View {
        switch item.content {
        case .action(let action): actionRow(action)
        case .view(let view): placeRow(lamp: view.lamp.map { Lamp($0) } ?? .idle, name: view.name, meta: view.meta, count: view.count)
        case .group(let group): placeRow(lamp: group.lamp.map { Lamp($0) } ?? .idle, name: group.name, meta: group.meta, count: group.count)
        case .session(let found): sessionRow(found)
        }
    }

    private var label: String {
        switch item.content {
        case .action(let action): [action.title, action.hint].compactMap { $0 }.joined(separator: ", ")
        case .view(let view): "\(view.name), \(view.meta)\(view.count.map { ", \($0)" } ?? "")"
        case .group(let group): "\(group.name), \(group.meta), \(group.count)"
        case .session(let found):
            [found.row.title.isEmpty ? SidebarOutline.untitled : found.row.title, found.row.archived ? nil : stateWords(found.row.state), found.pulls.isEmpty ? nil : "Pull request \(found.pulls.joined(separator: ", "))"].compactMap { $0 }.joined(separator: ", ")
        }
    }

    private func stateWords(_ state: SessionState) -> String? {
        switch state {
        case .working: "working"
        case .waiting: "needs you"
        case .active: "active"
        default: nil
        }
    }

    private func actionRow(_ action: SearchAction) -> some View {
        HStack(spacing: 8) {
            Image(systemName: action.icon).font(.system(size: 14)).foregroundStyle(Color.ghost.mutedForeground).frame(width: 16).padding(.horizontal, -2)
            Text(action.title).font(.geist(14, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
            Spacer(minLength: 0)
            if let hint = action.hint { Text(hint).font(.geist(12, relativeTo: .caption)).tracking(1.2).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
        }
    }

    private func placeRow(lamp: Lamp, name: String, meta: String, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LampDot(lamp: lamp)
                Text(name).font(.geist(14, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                Spacer(minLength: 0)
                if let count { Text("\(count)").font(.geist(12, relativeTo: .caption)).monospacedDigit().foregroundStyle(Color.ghost.mutedForeground) }
            }
            .frame(minHeight: 20)
            Text(meta).font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1).padding(.leading, 20)
        }
    }

    private func sessionRow(_ found: SearchSession) -> some View {
        let row = found.row
        let title = row.title.isEmpty ? SidebarOutline.untitled : row.title
        let time = SidebarOutline.when(row.archived ? row.archivedAt : row.lastActivityAt)
        let runs = found.runs.map { "\($0) run\($0 > 1 ? "s" : "")" }
        return HStack(alignment: .top, spacing: 8) {
            LampDot(lamp: Lamp(row.state)).frame(height: 20)
            VStack(alignment: .leading, spacing: 2) {
                // The time shows only while the whole title fits, as on the page.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(title).font(.geist(14, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        if let runs { Text(runs).font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
                        if !time.isEmpty { Text(time).font(.geist(12, relativeTo: .caption)).monospacedDigit().foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
                    }
                    Text(title).font(.geist(14, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 20)
                if !found.pulls.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(found.pulls, id: \.self) { PullTag(link: $0) }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}

/// A link as owner/repo#7969 drawn as the repo and the number. The repo gives way to a narrow row, and the number never does.
private struct PullTag: View {
    let link: String

    var body: some View {
        let at = link.lastIndex(of: "#") ?? link.endIndex
        HStack(spacing: 3) {
            Text(String(link[..<at])).lineLimit(1).truncationMode(.tail)
            Text(String(link[at...])).monospacedDigit().fontWeight(.medium).fixedSize()
        }
        .font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
    }
}

private struct HitPress: ButtonStyle {
    let radius: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.ghost.accent : .clear, in: RoundedRectangle(cornerRadius: radius))
    }
}

/// The page's `.lamp` in its ghost look: a hollow ring at rest, and a core in a dark socket while a session works or waits.
private enum Lamp {
    case idle, working, active, waiting

    init(_ lamp: ViewLamp) { self = lamp == .waiting ? .waiting : .working }
    init(_ state: SessionState) {
        switch state {
        case .working: self = .working
        case .waiting: self = .waiting
        case .active: self = .active
        default: self = .idle
        }
    }
}

private struct LampDot: View {
    let lamp: Lamp
    private let size: CGFloat = 8

    var body: some View {
        Group {
            if lamp == .idle {
                Circle().strokeBorder(Color.ghost.mutedForeground, lineWidth: 1)
            } else {
                let core = lamp == .waiting ? Color.ghost.warning : Color.ghost.eye
                Circle().fill(Color.ghost.socket)
                    .overlay(Circle().fill(core).frame(width: size * 0.58, height: size * 0.58))
                    .overlay(Circle().strokeBorder(Color.ghost.foreground.opacity(0.16), lineWidth: 1).padding(-1))
                    .shadow(color: lamp == .active ? .clear : core.opacity(0.45), radius: lamp == .waiting ? 4 : 2)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A line over the card saying what an unarchive did.
private struct ToastLine: View {
    let toast: SearchModel.Toast

    var body: some View {
        Text(toast.text).font(.geist(13, relativeTo: .footnote)).foregroundStyle(toast.problem ? Color.ghost.destructive : Color.ghost.foreground)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ghost.popover, in: RoundedRectangle(cornerRadius: GhostMetrics.current.md))
            .overlay(RoundedRectangle(cornerRadius: GhostMetrics.current.md).strokeBorder(Color.ghost.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Swipes a row sideways, as Gmail does: the row follows the finger over a backdrop that names the action, and letting go far enough, or with a flick,
/// takes it. Short of that it springs back. The edges are left to the system's back swipe.
private struct SwipeToTake<Content: View>: View {
    let onTake: () -> Void
    @ViewBuilder let content: Content
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var sideways = false

    private var armed: Bool { width > 0 && abs(offset) >= 0.4 * width }

    var body: some View {
        content
            .background(GeometryReader { geo in Color.clear.onAppear { width = geo.size.width }.onChange(of: geo.size.width) { _, now in width = now } })
            .offset(x: offset)
            .background(alignment: offset < 0 ? .trailing : .leading) {
                if offset != 0 {
                    ZStack(alignment: offset < 0 ? .trailing : .leading) {
                        (armed ? Color.ghost.successForeground : Color.ghost.popover)
                        Label("Unarchive", systemImage: "arrow.uturn.backward").font(.geist(12, weight: .medium, relativeTo: .caption))
                            .foregroundStyle(armed ? Color.ghost.background : Color.ghost.mutedForeground).padding(.horizontal, 16)
                    }
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged(drag).onEnded(release))
    }

    private func drag(_ move: DragGesture.Value) {
        if !sideways {
            let screen = width + 32
            guard move.startLocation.x > 20, move.startLocation.x < screen - 20, abs(move.translation.width) > 1.5 * abs(move.translation.height) else { return }
            sideways = true
        }
        offset = max(-width, min(width, move.translation.width))
    }

    private func release(_ move: DragGesture.Value) {
        defer { sideways = false }
        guard sideways else { return }
        let flick = abs(move.predictedEndTranslation.width) > 0.5 * width && abs(move.translation.width) > 24
        if armed || flick {
            withAnimation(.easeOut(duration: 0.16)) { offset = offset < 0 ? -width : width }
            onTake()
        } else {
            withAnimation(.spring(duration: 0.2)) { offset = 0 }
        }
    }
}
#endif
