import GhostShellKit
import SwiftUI

/// The Chips page: every task a session suggested that still waits, grouped by the chat that made it, with Start and Dismiss on each row (public/ui/chips.js).
struct ChipsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var store = ChipsPageStore()

    private var index: SessionIndex? { model.index }

    var body: some View {
        Group {
            if let index, index.features?.chips != true {
                ListFailure(text: "This GhostShell does not have the Chips page.", ruled: false, width: 50)
            } else if let chips = store.chips, let cards = store.cards {
                if chips.isEmpty { empty } else { ChipGroups(groups: groupChips(chips), cards: cards) }
            } else if let failure = store.failure {
                ListFailure(text: "Could not load chips: \(failure)", width: 50) { Task { await store.load() } }
            } else {
                LoadingLine(text: "Loading chips", width: 50)
            }
        }
        .pageHeader("Chips", note: store.chips.flatMap { $0.isEmpty ? nil : chipCountWords($0.count) })
        .ghostScreen()
        #if os(macOS)
        // The header keeps the page's ground in every state, as ChatScreen's does, so the empty page does not show the window's white above its grey.
        .toolbarBackground(Color.ghost.background, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        #endif
        .noteBar()
        // The list follows the count the feed carries, so a chip made, started or dismissed elsewhere shows without a relaunch.
        .task(id: index?.chipCount ?? 0) { store.bind(model); await store.load() }
        // The page also reads every 15 seconds while the app shows it, and when the app comes back, as public/app.js does.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled, model.visible { await store.load() }
            }
        }
        .onChange(of: model.visible) { _, shown in if shown { Task { await store.load() } } }
    }

    private var empty: some View {
        FlatEmpty(title: "No chips waiting.", text: "A chip is a task a session suggests. It shows here until you start it or dismiss it.", width: 50) { EmptyView() }
    }
}

private struct ChipGroups: View {
    let groups: [ChipGroup]
    let cards: ChipStore
    private let k = GhostMetrics.current.rem

    var body: some View {
        ScrollView {
            // No space inside a group or between its rows, only between groups (`.chips-group + .chips-group` in public/app.css).
            // NOTE: [20 Dec 2026] EK - Plain stacks, not a Section or pinned headers. On macOS a section header's title never reached the accessibility
            // tree, so VoiceOver and the shots could not read a group's heading. The headings scroll away rather than stick, see 11.49b in docs/parity.md.
            VStack(alignment: .leading, spacing: 1.5 * k) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        ChipGroupHead(group: group)
                        ForEach(group.chips, id: \.toolUseId) { chip in ChipRow(chip: chip, cards: cards) }
                    }
                }
            }
            .padding(.top, 1.25 * k)
            .padding(.bottom, 1.5 * k)
            .padding(.horizontal, k)
            .frame(maxWidth: 52 * k)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The group's heading: the chat that made its chips, which opens that chat, or the muted words for the chats this Mac no longer has, then how many chips it holds.
private struct ChipGroupHead: View {
    @Environment(AppModel.self) private var model
    let group: ChipGroup
    private let k = GhostMetrics.current.rem
    private let touch = macOr(CGFloat(0), 44)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0.5 * k) {
            if let id = group.sessionID {
                Button { model.navigator.openSession(id) } label: { title.foregroundStyle(Color.ghost.foreground).frame(minHeight: touch).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(group.title)
                    .accessibilityHint("Opens the chat")
            } else {
                title.foregroundStyle(Color.ghost.mutedForeground)
            }
            Text("\(group.chips.count)").font(.geist(0.875 * k)).monospacedDigit().foregroundStyle(Color.ghost.mutedForeground)
            Spacer(minLength: 0)
        }
        // A phone's heading is as tall as its 44pt button, so it takes no padding of its own.
        .padding(.vertical, macOr(0.5 * k, 0))
        .frame(maxWidth: .infinity, minHeight: touch, alignment: .leading)
        .background(Color.ghost.background)
        .overlay(alignment: .bottom) { Rule() }
    }

    private var title: some View {
        Text(group.title).font(.geist(0.875 * k, weight: .semibold)).lineLimit(1)
    }
}

/// One chip: its title and age, what it says, where it starts and opens, the account it uses and its prompt, with the card's buttons at the right.
private struct ChipRow: View {
    @Environment(AppModel.self) private var model
    let chip: ChipRecord
    let cards: ChipStore
    private let k = GhostMetrics.current.rem

    var body: some View {
        let id = chip.toolUseId
        let folder = chip.cwd ?? ""
        let state = cards.state(id, record: chip)
        // The page stacks every row at phone width, whatever room the buttons would leave.
        ChipRowLayout(column: k, row: 0.5 * k, least: macOr(10 * k, .infinity)) {
            info(state: state, folder: folder)
            ChipButtons(store: cards, id: id, record: chip, state: state, size: .regular) { start in
                Task { await press(start: start, folder: folder, line: start ? state.line : nil) }
            }
        }
        .padding(.vertical, 0.85 * k)
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .contain)
        .chipCardTasks(store: cards, state: state)
        .modifier(OfflineAlert(question: cards.offlineBinding(id)) { question in Task { said(await cards.startHere(id, question), start: true, line: nil) } })
    }

    private func info(state: ChipCardState, folder: String) -> some View {
        VStack(alignment: .leading, spacing: 0.2 * k) {
            HStack(alignment: .firstTextBaseline, spacing: 0.75 * k) {
                Text(chip.title.isEmpty ? "Untitled task" : chip.title).font(.geist(0.9375 * k, weight: .semibold)).foregroundStyle(Color.ghost.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .cssLine(.sans(0.9375 * k, weight: .semibold), 0.9375 * 1.4 * k)
                Spacer(minLength: 0)
                Text(chipAgeWords(chip.at)).font(.geist(0.75 * k)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
            }
            if !chip.tldr.isEmpty {
                Text(chip.tldr).font(.geist(0.875 * k)).foregroundStyle(Color.ghost.foreground).fixedSize(horizontal: false, vertical: true).noticeLine()
            }
            meta(GroupRules.chipStartsIn(folder: folder, home: cards.home, model: GroupRules.chipValue(record: chip.model, input: nil), effort: GroupRules.chipValue(record: chip.effort, input: nil), computer: chip.computer))
                .accessibilityIdentifier("chip-starts-in")
            if let opens = chip.opensIn, !opens.isEmpty { meta(chipOpensWords(opens)) }
            if let line = state.line { ChipAccountLineView(line: line, tint: Color.ghost.foreground) }
            if let problem = state.problem, state.line != nil { meta(problem, tint: Color.ghost.destructive) }
            if !chip.prompt.isEmpty { prompt }
        }
    }

    private func meta(_ text: String, tint: Color = Color.ghost.mutedForeground) -> some View {
        // `.chip-row-meta` has a 1.25rem line height over its 0.75rem text.
        Text(verbatim: text).font(.geistMono(0.75 * k)).foregroundStyle(tint).ghostLeading(0.75 * k, 1.25 / 0.75).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var prompt: some View {
        DisclosureGroup {
            ToolIO(text: ChatText.clip(chip.prompt, lines: 60), maxHeight: 16 * k).padding(.top, 0.4 * k)
        } label: {
            Text("Prompt").font(.geist(0.75 * k)).foregroundStyle(Color.ghost.mutedForeground).frame(minHeight: macOr(CGFloat(0), 44))
        }
        .tint(macOr(Color?.none, Color.ghost.mutedForeground))
        .padding(.top, 0.15 * k)
    }

    /// Start and Dismiss go through the chat card's own press. A refusal with no account line to carry it is said in the toast, and a settled chip is said there too.
    private func press(start: Bool, folder: String, line: ChipAccountLine?) async {
        said(await cards.press(start: start, chip, folder: folder, line: line), start: start, line: line)
    }

    private func said(_ done: Bool, start: Bool, line: ChipAccountLine?) {
        let id = chip.toolUseId
        let title = chip.title
        if done {
            model.routines.say(RoutineNote(text: "\(start ? "Started" : "Dismissed") “\(title)”.", open: start ? cards.chips[id]?.startedId : nil))
        } else if line == nil, let problem = cards.problems[id] {
            model.routines.say(RoutineNote(text: problem, isProblem: true))
        }
    }
}

/// The page's row grid: the info in a column that takes what is left, the buttons at the right, and the buttons under the info when the column would get less than `least`.
private struct ChipRowLayout: Layout {
    let column: CGFloat
    let row: CGFloat
    let least: CGFloat

    private func side(_ width: CGFloat, _ controls: CGSize) -> Bool { width - controls.width - column >= least }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let controls = subviews[1].sizeThatFits(.unspecified)
        guard let width = proposal.width, width.isFinite else { return CGSize(width: subviews[0].sizeThatFits(.unspecified).width + column + controls.width, height: controls.height) }
        if side(width, controls) {
            let info = subviews[0].sizeThatFits(ProposedViewSize(width: width - controls.width - column, height: nil))
            return CGSize(width: width, height: max(info.height, controls.height))
        }
        // Stacked, the buttons may wrap, so they are measured at the row's width.
        let info = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let stacked = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: info.height + row + stacked.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let controls = subviews[1].sizeThatFits(.unspecified)
        if side(bounds.width, controls) {
            subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width - controls.width - column, height: nil))
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
        } else {
            let info = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + info.height + row), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
