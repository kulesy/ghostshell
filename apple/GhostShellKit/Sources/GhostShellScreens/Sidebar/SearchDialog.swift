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
    /// The selected result, held by key so results coming and going around it do not move it. It starts on the first.
    var held = SearchHold.first
    /// Counts what a key, typing or a chip did to the selection, so the list scrolls to it. The pointer selects what it is already over and does not.
    var follow = 0
    /// Where the pointer last was, so only a move selects.
    var pointer: CGPoint?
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

    /// Takes the session out of the list at once and asks the server to unarchive it. A refusal puts it back, says why and returns false.
    func unarchive(_ row: SessionRow, client: GhostShellClient?, refresh: @escaping () async -> Void) async -> Bool {
        guard gone.insert(row.id).inserted else { return true }
        do {
            guard let client else { throw GhostShellError.unreachable }
            let reply = try await client.archiveSession(row.id, archived: false)
            say("Unarchived \u{201C}\(row.title.isEmpty ? SidebarOutline.untitled : row.title)\u{201D}\(OrganiseRules.withSubs(reply.subs)).")
            await refresh()
            return true
        } catch {
            gone.remove(row.id)
            say(error.localizedDescription, problem: true)
            return false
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

/// The page's search dialog. A phone draws a card near the top of the sidebar's screen. The Mac draws it as the page does above 40rem: a 32rem card
/// in the middle of the window over a dimmed page, with the key hints in a footer, and every key the page binds.
struct SearchDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    @State private var search = SearchModel()
    @FocusState private var focused: Bool
    @State private var caret: TextSelection?
    #if os(macOS)
    @State private var closeLit = false
    @State private var litChip: SearchChip?
    #endif
    private let metrics = GhostMetrics.current

    private func close() { model.navigator.closeSearch() }

    /// The sections on show, the results in one run, their keys and where each section starts, which the keys and the selection read.
    private struct Laid {
        var sections: [SearchSection] = []
        var flat: [SearchItem] { sections.flatMap(\.items) }
        var keys: [String] { flat.map(\.id) }
        var starts: [Int] { var count = 0; return sections.map { section in defer { count += section.items.count }; return count } }
    }

    private var laid: Laid {
        guard let index = model.index else { return Laid() }
        let kept = search.archived.filter { !search.gone.contains($0.id) }
        let scheduled = model.routines.features.scheduled ? model.routines.scheduled ?? [] : []
        #if os(macOS)
        let (newHint, newHomeHint): (String?, String?) = ("\u{2318}N", "\u{21E7}\u{2318}N")
        #else
        let (newHint, newHomeHint): (String?, String?) = (nil, nil)
        #endif
        return Laid(sections: SearchRules.sections(search.chip, index: index, archived: kept, query: search.query, scheduled: scheduled, links: search.pulls.links,
                                                   idleRoutines: state.idleRoutines, newHint: newHint, newHomeHint: newHomeHint).filter { !$0.items.isEmpty })
    }

    var body: some View {
        let laid = laid
        let keys = laid.keys
        let pick = search.held.selected(in: keys)
        Group {
            #if os(iOS)
            phone(laid, pick: pick)
            #else
            desktop(laid, keys: keys, pick: pick)
            #endif
        }
        .onChange(of: keys) { _, keys in search.held = search.held.settled(in: keys) }
    }

    // MARK: Shared

    private func chooseChip(_ chip: SearchChip) {
        search.chip = chip
        focused = true
    }

    private func results(_ laid: Laid, pick: Int, narrow: Bool = true) -> some View {
        let k = metrics.scale
        let selectedID = laid.flat.indices.contains(pick) ? laid.flat[pick].id : nil
        return VStack(spacing: 0) {
            if laid.sections.isEmpty {
                Text(model.index == nil ? "Loading sessions" : SearchRules.emptyText(search.chip, query: search.query, reading: search.pulls.reading))
                    .font(.geist(14 * k, relativeTo: .body)).multilineTextAlignment(.center).foregroundStyle(Color.ghost.foreground)
                    .frame(maxWidth: .infinity, minHeight: metrics.line).padding(.vertical, 24 * k).padding(.horizontal, 16 * k)
            }
            ForEach(Array(laid.sections.enumerated()), id: \.element.id) { at, section in
                VStack(spacing: 0) {
                    Text(section.title).font(.geist(12 * k, weight: .medium, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
                        .padding(.horizontal, 8 * k).padding(.vertical, 6 * k).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                        .id("heading:\(section.id)")
                    ForEach(section.items) { item in hit(item, selected: item.id == selectedID, at: laid.keys.firstIndex(of: item.id) ?? 0, laid: laid, narrow: narrow) }
                }
                .padding(.horizontal, 8 * k).padding(.top, at == 0 ? 4 * k : 0).padding(.bottom, 4 * k)
            }
        }
    }

    @ViewBuilder private func hit(_ item: SearchItem, selected: Bool, at: Int, laid: Laid, narrow: Bool) -> some View {
        if case .session(let found) = item.content, found.row.archived {
            #if os(iOS)
            SwipeToTake(onTake: { unarchive(item, laid: laid) }) { SearchHit(item: item, selected: selected) { open(item) } }
                .accessibilityAction(named: "Unarchive") { unarchive(item, laid: laid) }
            #else
            row(item, selected: selected, at: at, laid: laid, narrow: narrow)
                .accessibilityAction(named: "Unarchive") { unarchive(item, laid: laid) }
            #endif
        } else {
            row(item, selected: selected, at: at, laid: laid, narrow: narrow)
        }
    }

    @ViewBuilder private func row(_ item: SearchItem, selected: Bool, at: Int, laid: Laid, narrow: Bool) -> some View {
        let hit = SearchHit(item: item, selected: selected, narrow: narrow) { open(item) }.id(item.id)
        #if os(macOS)
        // Only a move selects, so a list that scrolls under a still pointer keeps the selection a key gave it.
        hit.onContinuousHover(coordinateSpace: .global) { phase in
            guard case .active(let point) = phase, search.pointer != point else { return }
            search.pointer = point
            if at != search.held.selected(in: laid.keys) { search.held = .at(laid.keys, at) }
        }
        #else
        hit
        #endif
    }

    /// Takes an archived session out of the list at once and moves the selection beside it, held by key so the session coming back in Sessions does
    /// not move it. A refusal puts the selection back on the session, unless it has been moved on since.
    private func unarchive(_ item: SearchItem, laid: Laid) {
        guard case .session(let found) = item.content, found.row.archived else { return }
        let keys = laid.keys
        let was = search.held.selected(in: keys)
        let beside = keys.indices.contains(was) && keys[was] == item.id ? SearchHold.beside(keys, was) : nil
        if let beside { search.held = beside; search.follow += 1 }
        Task {
            let done = await search.unarchive(found.row, client: model.client) { await model.refreshIndex() }
            if !done, let beside, search.held.key == beside.key { search.held = SearchHold(key: item.id, at: was) }
        }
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
        case .session(let found):
            #if os(macOS)
            model.navigator.openSession(found.row.id, focusingComposer: true)
            #else
            model.navigator.openSession(found.row.id)
            #endif
        case .action(let action): perform(action.target)
        }
    }

    private func perform(_ target: SearchTarget) {
        switch target {
        case .newSession: model.newSession()
        case .newSessionInHome: model.navigator.startSession(NewSessionStart())
        case .routines: model.navigator.show(page: "routines") { RoutinesScreen() }
        case .scheduled: model.navigator.show(page: "scheduled") { ScheduledScreen() }
        case .scheduledNew: model.navigator.show { ScheduledFormScreen(id: nil) }
        case .scheduledForm(let id): model.navigator.show { ScheduledFormScreen(id: id) }
        }
    }

    // MARK: Phone

    #if os(iOS)
    private func phone(_ laid: Laid, pick: Int) -> some View {
        GeometryReader { geo in
            let screen = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let top = max(screen * 0.12 - geo.safeAreaInsets.top, 16)
            let room = max(120, min(300, geo.size.height - top - 48 - 52 - 16))
            ZStack(alignment: .top) {
                Color.black.opacity(0.5).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                card(laid, pick: pick, room: room)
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
        .onChange(of: search.query) { search.held = .first }
        .onChange(of: search.chip) { search.held = .first }
    }

    private func card(_ laid: Laid, pick: Int, room: CGFloat) -> some View {
        VStack(spacing: 0) {
            field(laid, pick: pick)
            chips
            // The card fits its content, as the page's does, and scrolls only past `room`.
            HuggingScroll(maxHeight: room) { results(laid, pick: pick) }
                .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity)
        .background(Color.ghost.popover)
        .clipShape(RoundedRectangle(cornerRadius: metrics.md))
        .padding(1)
        .background(Color.ghost.background, in: RoundedRectangle(cornerRadius: metrics.lg))
        .overlay(RoundedRectangle(cornerRadius: metrics.lg).strokeBorder(Color.ghost.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    private func field(_ laid: Laid, pick: Int) -> some View {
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
                .onSubmit { if let first = laid.flat.first { open(first) } }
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
                    Button { chooseChip(chip) } label: {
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
    #endif

    // MARK: Mac

    #if os(macOS)
    private func desktop(_ laid: Laid, keys: [String], pick: Int) -> some View {
        let flat = laid.flat
        var canUnarchive = false
        if flat.indices.contains(pick), case .session(let found) = flat[pick].content { canUnarchive = found.row.archived }
        let rem = metrics.rem
        return GeometryReader { geo in
            let height = geo.size.height
            let width = geo.size.width
            // The page's 40rem breakpoint, where it moves the card from the middle of the window to 12% down it. The card keeps 1rem clear of both ends.
            let narrow = width <= 640
            ZStack {
                Color.black.opacity(0.5)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                card(laid, keys: keys, pick: pick, canUnarchive: canUnarchive, width: width, height: height - 2 * rem)
                    .frame(maxWidth: 32 * rem)
                    .padding(.horizontal, rem)
                    .padding(.top, narrow ? max(0.12 * height, rem) : 0)
                    .frame(maxHeight: .infinity, alignment: narrow ? .top : .center)
                if let toast = search.toast {
                    ToastLine(toast: toast).frame(maxWidth: 32 * rem).padding(rem).frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: search.toast)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onExitCommand(perform: close)
        .task { await search.load(model.client) }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: search.query) { search.held = .first; search.follow += 1 }
        .onChange(of: search.chip) { search.held = .first; search.follow += 1 }
    }

    private func card(_ laid: Laid, keys: [String], pick: Int, canUnarchive: Bool, width: CGFloat, height: CGFloat) -> some View {
        let narrow = width <= 640
        // What the field, the chips, the footer and the border leave for the list.
        let room = min(300, height - 8.6 * metrics.rem)
        return VStack(spacing: 0) {
            field(laid, keys: keys, pick: pick, canUnarchive: canUnarchive, font: width < 768 ? metrics.rem : 0.875 * metrics.rem)
            chips(narrow: narrow)
            ScrollViewReader { proxy in
                HuggingScroll(maxHeight: room, fades: .bottom) { results(laid, pick: pick, narrow: narrow) }
                    .scrollIndicators(.never)
                    .task(id: search.follow) {
                        guard search.follow > 0 else { return }
                        await Task.yield()
                        let flat = laid.flat
                        guard flat.indices.contains(pick) else { return }
                        // The heading comes into sight with the first result under it, as the page's list does.
                        if let section = laid.sections.first(where: { $0.items.first?.id == flat[pick].id }) { proxy.scrollTo("heading:\(section.id)") }
                        proxy.scrollTo(flat[pick].id)
                    }
            }
            footer(canUnarchive: canUnarchive)
        }
        .background(Color.ghost.popover)
        .clipShape(GhostCorner(metrics.md))
        .padding(1)
        .background(Color.ghost.background, in: GhostCorner(metrics.lg))
        .overlay(GhostCorner(metrics.lg).strokeBorder(Color.ghost.border, lineWidth: 1))
        // The page's --shadow-lg, whose two shadows fall from a box 3px and 4px inside the card.
        .background {
            ZStack {
                GhostCorner(metrics.lg).inset(by: 3).fill(Color.ghost.popover.shadow(.drop(color: .black.opacity(0.1), radius: 7.5, y: 10)))
                GhostCorner(metrics.lg).inset(by: 4).fill(Color.ghost.popover.shadow(.drop(color: .black.opacity(0.1), radius: 3, y: 4)))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func field(_ laid: Laid, keys: [String], pick: Int, canUnarchive: Bool, font: CGFloat) -> some View {
        @Bindable var search = search
        let rem = metrics.rem
        return HStack(spacing: 0.5 * rem) {
            PageIcon(.search, size: rem).foregroundStyle(Color.ghost.foreground).opacity(0.5)
            TextField("", text: $search.query, selection: $caret, prompt: Text("Search").foregroundStyle(Color.ghost.mutedForeground))
                .textFieldStyle(.plain)
                .font(.geist(font, relativeTo: .body))
                // The browser's own start padding on the page's input.
                .padding(.leading, 2)
                .focused($focused)
                .autocorrectionDisabled()
                .accessibilityLabel("Search")
                .onKeyPress(phases: [.down, .repeat]) { press in handle(press, laid: laid, keys: keys, pick: pick, canUnarchive: canUnarchive) }
                .onSubmit { if laid.flat.indices.contains(pick) { open(laid.flat[pick]) } }
        }
        .padding(.leading, 0.75 * rem)
        .padding(.trailing, 2.75 * rem)
        .frame(height: 3 * rem)
        .overlay(alignment: .trailing) {
            Button(action: close) {
                PageIcon(.x, size: rem).foregroundStyle(Color.ghost.foreground).opacity(closeLit ? 1 : 0.7).frame(width: rem, height: rem).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { closeLit = $0 }
            .padding(.trailing, rem)
            .accessibilityLabel("Close search")
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
    }

    private func chips(narrow: Bool) -> some View {
        let rem = metrics.rem
        let inset = (narrow ? 0.25 : 0.75) * rem
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: narrow ? 0 : 0.25 * rem) {
                    ForEach(SearchChip.allCases) { chip in
                        let picked = search.chip == chip
                        Button { chooseChip(chip) } label: {
                            Text(chip.title).font(.geist(0.875 * rem, weight: .medium, relativeTo: .subheadline)).fixedSize()
                                .foregroundStyle(picked ? Color.ghost.accentForeground : litChip == chip ? Color.ghost.foreground : Color.ghost.mutedForeground)
                                .padding(.horizontal, (narrow ? 0.25 : 0.5) * rem)
                                .frame(height: 2 * rem)
                                .background(picked ? Color.ghost.accent : .clear, in: GhostCorner(metrics.md))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { over in if over { litChip = chip } else if litChip == chip { litChip = nil } }
                        .accessibilityLabel(chip.title)
                        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
                        // On the end chips and not the row, so scrolling to one brings its margin into view.
                        .padding(.leading, chip == SearchChip.allCases.first ? inset : 0)
                        .padding(.trailing, chip == SearchChip.allCases.last ? inset : 0)
                    }
                }
            }
            .onChange(of: search.chip) { _, chip in proxy.scrollTo(chip.id) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 0.5 * rem).padding(.bottom, 0.6 * rem + 1)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
    }

    private func footer(canUnarchive: Bool) -> some View {
        HStack(spacing: 1.25 * metrics.rem) {
            hint("Close", "Esc")
            hint("Change type", "\u{2190}", "\u{2192}")
            hint("Open", "\u{21B5}")
            if canUnarchive { hint("Unarchive", "\u{21E7}\u{21B5}") }
            Spacer(minLength: 0)
        }
        .font(.geist(0.75 * metrics.rem, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
        .padding(.horizontal, 0.75 * metrics.rem).padding(.vertical, 0.5 * metrics.rem).padding(.top, 1)
        .overlay(alignment: .top) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func hint(_ words: String, _ caps: String...) -> some View {
        HStack(spacing: 0.375 * metrics.rem) {
            Text(words)
            ForEach(caps, id: \.self) { KeyCap(text: $0) }
        }
        .fixedSize()
    }

    /// The page's keys: Esc closes, the arrows change the type only from the edge of the text, up and down move the selection (Command to the ends,
    /// Option by section), Home and End go to the ends, Return opens and Shift+Return unarchives.
    private func handle(_ press: KeyPress, laid: Laid, keys: [String], pick: Int, canUnarchive: Bool) -> KeyPress.Result {
        let flat = laid.flat
        func go(_ to: SearchHold) { search.held = to; search.follow += 1 }
        func shift(_ by: Int) {
            search.chip = SearchChip.allCases[max(0, min(SearchChip.allCases.count - 1, (SearchChip.allCases.firstIndex(of: search.chip) ?? 0) + by))]
            search.held = .first
            search.follow += 1
        }
        let last = max(keys.count - 1, 0)
        switch press.key {
        case .escape: close()
        case .rightArrow where atEdge(right: true): shift(1)
        case .leftArrow where atEdge(right: false): shift(-1)
        case .upArrow, .downArrow:
            let by = press.key == .downArrow ? 1 : -1
            if press.modifiers.contains(.command) { go(.at(keys, by > 0 ? last : 0)) }
            else if press.modifiers.contains(.option) {
                // Option jumps to the first result of the next or the previous section, and steps by one when there is none.
                let starts = laid.starts
                let here = starts.filter { $0 <= pick }.count - 1
                let to = starts.indices.contains(here + by) && here + by >= 0 ? starts[here + by] : nil
                go(to.map { SearchHold.at(keys, $0) } ?? SearchHold.step(keys, from: pick, by: by))
            } else { go(SearchHold.step(keys, from: pick, by: by)) }
        case .home: go(.at(keys, 0))
        case .end: go(.at(keys, last))
        case .return:
            if press.modifiers.contains(.shift) { if canUnarchive { unarchive(flat[pick], laid: laid) } }
            else if flat.indices.contains(pick) { open(flat[pick]) }
        default: return .ignored
        }
        return .handled
    }

    /// Whether the caret is at the start or the end of the text, where an arrow changes the type and elsewhere moves the caret.
    private func atEdge(right: Bool) -> Bool {
        let text = search.query
        guard case .selection(let range)? = caret?.indices else { return text.isEmpty }
        return right ? range.lowerBound == text.endIndex : range.upperBound == text.startIndex
    }
    #endif
}

#if os(macOS)
/// The page's `kbd`: a muted chip 1.25rem tall.
private struct KeyCap: View {
    let text: String

    var body: some View {
        let metrics = GhostMetrics.current
        Text(text).font(.geist(0.75 * metrics.rem, weight: .medium, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
            .padding(.horizontal, 0.25 * metrics.rem).frame(minWidth: 1.25 * metrics.rem, minHeight: 1.25 * metrics.rem).fixedSize()
            .background(Color.ghost.muted, in: GhostCorner(metrics.sm))
    }
}

/// Gives its one view the width it asks for, up to `width`.
private struct Capped: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? width, width), height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
#endif

/// One result, as wide as the card. A view or group has its second line under its name in a narrow window and beside it in a wide one.
private struct SearchHit: View {
    let item: SearchItem
    var selected = false
    var narrow = true
    let open: () -> Void
    private let metrics = GhostMetrics.current
    private var k: CGFloat { metrics.scale }

    var body: some View {
        Button(action: open) {
            content.padding(.horizontal, 8 * k).padding(.vertical, 12 * k).frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Color.ghost.accent : Color.ghost.popover, in: GhostCorner(metrics.sm))
                .overlay { if selected { GhostCorner(metrics.sm).strokeBorder(metrics.touch ? Color.ghost.border : Color.ghost.sidebarForeground.opacity(0.16), lineWidth: 1) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(HitPress(radius: metrics.sm))
        .accessibilityLabel(label)
        .accessibilityIdentifier("search-hit")
        .accessibilityValue(selected ? "selected" : "")
    }

    @ViewBuilder private var content: some View {
        switch item.content {
        case .action(let action): actionRow(action)
        case .view(let view): placeRow(lamp: lampState(view.lamp), name: view.name, meta: view.meta, count: view.count)
        case .group(let group): placeRow(lamp: lampState(group.lamp), name: group.name, meta: group.meta, count: group.count)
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
        HStack(spacing: 8 * k) {
            icon(action.icon).foregroundStyle(Color.ghost.mutedForeground).frame(width: 16 * k).padding(.horizontal, -2 * k)
            Text(action.title).font(.geist(14 * k, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
            Spacer(minLength: 0)
            if let hint = action.hint { Text(hint).font(.geist(12 * k, relativeTo: .caption)).tracking(1.2 * k).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
        }
        .frame(minHeight: metrics.line)
    }

    /// The page's icon for the symbol `SearchRules` names. The iPhone draws the symbol.
    private func icon(_ symbol: String) -> some View {
        #if os(macOS)
        let shape: PageIconShape = switch symbol {
        case "calendar.badge.clock": .calendarClock
        case "calendar.badge.plus": .calendarPlus
        default: .messageSquarePlus
        }
        return PageIcon(shape, size: metrics.rem)
        #else
        return Image(systemName: symbol).font(.system(size: 14))
        #endif
    }

    private func lamp(_ state: String?) -> some View {
        ChatLamp(state: state).scaleEffect(k).frame(width: 8 * k, height: 8 * k).accessibilityHidden(true)
    }

    private func placeRow(lamp: String?, name: String, meta: String, count: Int?) -> some View {
        let more = Text(meta).font(.geist(12 * k, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8 * k) {
                self.lamp(lamp)
                Text(name).font(.geist(14 * k, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                #if os(macOS)
                // The page's 45% of a row in its widest card, 32rem less the border and both paddings.
                if !narrow { Capped(width: 0.45 * (30 * metrics.rem - 2)) { more }.layoutPriority(1) }
                #endif
                if let count { Text("\(count)").font(.geist(12 * k, relativeTo: .caption)).monospacedDigit().foregroundStyle(Color.ghost.mutedForeground).fixedSize().layoutPriority(2) }
            }
            .frame(minHeight: 20 * k)
            if narrow { more.padding(.leading, 20 * k) }
        }
    }

    private func sessionRow(_ found: SearchSession) -> some View {
        let row = found.row
        let title = row.title.isEmpty ? SidebarOutline.untitled : row.title
        let time = SidebarOutline.when(row.archived ? row.archivedAt : row.lastActivityAt)
        let runs = found.runs.map { "\($0) run\($0 > 1 ? "s" : "")" }
        return HStack(alignment: .top, spacing: 8 * k) {
            lamp(lampState(row.state)).frame(height: 20 * k)
            VStack(alignment: .leading, spacing: 2 * k) {
                // The time shows only while the whole title fits, as on the page.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8 * k) {
                        Text(title).font(.geist(14 * k, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        if let runs { Text(runs).font(.geist(12 * k, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
                        if !time.isEmpty { Text(time).font(.geist(12 * k, relativeTo: .caption)).monospacedDigit().foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
                    }
                    Text(title).font(.geist(14 * k, relativeTo: .body)).foregroundStyle(Color.ghost.foreground).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 20 * k)
                .help(title)
                if !found.pulls.isEmpty {
                    FlowLayout(spacing: 12 * k, lineSpacing: 0) {
                        ForEach(found.pulls, id: \.self) { PullTag(link: $0) }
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
        let k = GhostMetrics.current.scale
        HStack(spacing: 3 * k) {
            Text(String(link[..<at])).lineLimit(1).truncationMode(.tail)
            Text(String(link[at...])).monospacedDigit().fontWeight(.medium).fixedSize()
        }
        .font(.geist(12 * k, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
        .frame(minHeight: 16 * k)
        .help("\(link[..<at]) \(link[at...])")
    }
}

private extension GhostMetrics {
    /// The page's 1.25rem line of a result's text, which a pointer's row is built on. A finger's row keeps the height of its own text.
    var line: CGFloat? { touch ? nil : 1.25 * rem }
}

private struct HitPress: ButtonStyle {
    let radius: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.ghost.accent : .clear, in: GhostCorner(radius))
    }
}

/// The page's `data-state` word for a lamp, which `ChatLamp` draws.
private func lampState(_ lamp: ViewLamp?) -> String? { lamp.map { $0 == .waiting ? "waiting" : "working" } }

private func lampState(_ state: SessionState) -> String? {
    switch state {
    case .working: "working"
    case .waiting: "waiting"
    case .active: "active"
    default: nil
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

#if os(iOS)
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
