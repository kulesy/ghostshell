import GhostShellKit
import SwiftUI

// Ported from SubagentsTab in public/ui/subagents.js and the `.agent` rules of public/group.css. Change them together.
// The iPhone shows the cards in a sheet and the Mac in the side panel. Sizes are in `rem`, which is 16pt on the iPhone and 15pt on the Mac.

private extension View {
    /// The Mac names a button by its subject, as the page's button text reads, since a card's several lines give it no name.
    @ViewBuilder func named(_ name: String) -> some View {
        #if os(macOS)
        accessibilityLabel(name)
        #else
        self
        #endif
    }
}

/// The page's subagent cards: the running ones, then a fold of the finished ones. Each card opens to the subagent's recent steps and, once it has ended, its reply.
/// `active` is whether they are on show: the Mac panel keeps its tabs mounted, and a tab out of sight draws no clock and asks for nothing.
struct AgentCards: View {
    let agents: [HeardAgent]
    var active = true
    @State private var opened: Set<String> = []
    @State private var foldOpen = false
    @State private var foldHover = false
    @FocusState private var focus: String?
    /// The focused card, kept one turn longer than `focus`, which can clear before the move of that card is seen.
    @State private var lastFocus: String?
    private static let rem = GhostMetrics.current.rem
    private static let touch = GhostMetrics.current.touch

    var body: some View {
        let (running, finished) = ChatAgents.parts(agents)
        VStack(alignment: .leading, spacing: Self.touch ? 0.75 * Self.rem : 1.25 * Self.rem) {
            if !running.isEmpty {
                VStack(alignment: .leading, spacing: 0.5 * Self.rem) {
                    Text(verbatim: "Running (\(running.count))").font(ChatStyle.body).fontWeight(.medium)
                    cards(running)
                }
            }
            if !finished.isEmpty {
                VStack(alignment: .leading, spacing: Self.touch ? 0.5 * Self.rem : 0) {
                    fold(finished.count)
                    if foldOpen { cards(finished) }
                }
            }
        }
        // A card that was open or focused and has just finished moves to the fold, which opens for it so it does not vanish from under the reader.
        // The move draws the card anew, so focus goes back to it.
        .onChange(of: focus) { _, now in
            if let now { lastFocus = now } else { DispatchQueue.main.async { if focus == nil { lastFocus = nil } } }
        }
        .onChange(of: agents) { before, now in
            let moved = ChatAgents.movedToFinished(before: before, agents: now)
            guard !moved.isEmpty else { return }
            let held = focus ?? lastFocus
            if ChatAgents.foldMustOpen(moved: moved, opened: opened, focused: held) { foldOpen = true }
            if let held, moved.contains(held) { DispatchQueue.main.async { focus = held } }
        }
    }

    private func fold(_ count: Int) -> some View {
        let label = ChatAgents.finishedLabel(count)
        let ink = AnyShapeStyle(foldHover ? Color.ghost.accentForeground : Color.ghost.foreground)
        return Button { foldOpen.toggle() } label: {
            HStack(spacing: 0.5 * Self.rem) {
                Text(verbatim: label).fontWeight(Self.touch ? .medium : .semibold)
                Spacer(minLength: 0.5 * Self.rem)
                Chevron(open: foldOpen, size: Self.rem, phone: 9).foregroundStyle(Self.touch ? ChatStyle.muted : ink)
            }
            .font(Self.touch ? ChatStyle.body : Font.geist(0.75 * Self.rem, weight: .semibold))
            .padding(.vertical, Self.touch ? 0 : 0.25 * Self.rem)
            .frame(minHeight: Self.touch ? GhostMetrics.current.target : 0)
            .background { if foldHover, !Self.touch { GhostCorner(GhostMetrics.current.md).fill(Color.ghost.accent) } }
            .foregroundStyle(Self.touch ? AnyShapeStyle(.primary) : ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { foldHover = $0 }
        .named(label)
        .accessibilityValue(foldOpen ? "expanded" : "collapsed")
        .accessibilityIdentifier("agents-finished")
    }

    private func cards(_ list: [HeardAgent]) -> some View {
        VStack(alignment: .leading, spacing: 0.5 * Self.rem) {
            ForEach(list) { heard in
                AgentCard(heard: heard, open: opened.contains(heard.id), active: active, focus: $focus) {
                    if opened.contains(heard.id) { opened.remove(heard.id) } else { opened.insert(heard.id) }
                }
            }
        }
    }
}

/// The page's disclosure chevron, which turns a quarter when its row opens. The iPhone keeps the system one it was drawn with.
private struct Chevron: View {
    let open: Bool
    let size: CGFloat
    let phone: CGFloat

    var body: some View {
        Group {
            #if os(macOS)
            PageIcon(.chevron, size: size)
            #else
            Image(systemName: "chevron.right").font(.system(size: phone, weight: .semibold))
            #endif
        }
        .rotationEffect(.degrees(open ? 90 : 0))
    }
}

private struct AgentCard: View {
    @Environment(ChatModel.self) private var model
    let heard: HeardAgent
    let open: Bool
    let active: Bool
    var focus: FocusState<String?>.Binding
    let toggle: () -> Void
    @State private var detail: SubagentDetail?
    @State private var problem = ""
    @State private var hover = false

    /// How often an open subagent that is still running is read again, as on the page.
    private static let pollSeconds = 3.0
    private static let rem = GhostMetrics.current.rem
    private static let touch = GhostMetrics.current.touch

    private static let replyRadius = touch ? ChatStyle.radiusInner : GhostMetrics.current.md

    private var failed: Bool { heard.agent.state == .failed }
    private var tint: Color { failed ? (Self.touch ? Color.ghost.destructive : Color.ghost.foreground.mix(with: Color.ghost.destructive, by: 0.6)) : Color.ghost.foreground }
    /// The page's `--radius-xl`. The phone's 11 is what it draws, where the 4 in `ChatStyle.radiusCard` is the fallback used when the corner shape is unsupported.
    private var shape: GhostCorner { GhostCorner(Self.touch ? 11 : GhostMetrics.current.xl) }
    private var title: String { heard.agent.description.isEmpty ? (heard.agent.type.isEmpty ? "Subagent" : heard.agent.type) : heard.agent.description }
    private var polls: Bool { ChatAgents.pollsDetail(open: open, active: active, state: heard.agent.state) }

    var body: some View {
        let agent = heard.agent
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 0.25 * Self.rem) {
                    HStack(spacing: 0.5 * Self.rem) {
                        Text(verbatim: agent.type.isEmpty ? "Agent" : agent.type)
                            .font(ChatStyle.chipFont).lineLimit(1).truncationMode(.tail)
                            .padding(.horizontal, 0.5 * Self.rem + 1).padding(.vertical, 0.125 * Self.rem + 1)
                            .overlay(Capsule().strokeBorder(ChatStyle.border))
                        Spacer(minLength: 0.5 * Self.rem)
                        Chevron(open: open, size: 0.875 * Self.rem, phone: 11).foregroundStyle(ChatStyle.muted)
                    }
                    Text(verbatim: title)
                        .font(Font.geist(15 * GhostMetrics.current.scale, weight: .semibold)).lineLimit(open ? nil : 2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    meta(agent)
                    if let action = agent.action, !action.isEmpty {
                        HStack(spacing: 0.5 * Self.rem) {
                            ChatLamp(state: Self.lamp(agent.state))
                            Text(verbatim: action).font(Font.geist(13 * GhostMetrics.current.scale)).foregroundStyle(failed ? tint : Color.ghost.foreground).lineLimit(1).truncationMode(.tail)
                        }
                        .padding(.top, 0.125 * Self.rem)
                    }
                }
                .padding(0.75 * Self.rem)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { if hover, !Self.touch { shape.fill(Color.ghost.accent.opacity(0.6)) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused(focus, equals: heard.id)
            .focusEffectDisabled()
            // The page's `:focus-visible` ring, 2px outside the button.
            .overlay { if focus.wrappedValue == heard.id, !Self.touch { GhostCorner(GhostMetrics.current.xl + 2).strokeBorder(Color.ghost.ring, lineWidth: 2).padding(-2) } }
            .onHover { hover = $0 }
            .named(title)
            .accessibilityValue(open ? "expanded" : "collapsed")
            .accessibilityIdentifier("agent-card")
            if open {
                Divider().overlay(Color.ghost.border)
                details.padding(0.75 * Self.rem)
            }
        }
        .background { ZStack { shape.fill(Color.ghost.background); shape.fill(Color.ghost.muted.opacity(0.55)) } }
        .overlay(shape.strokeBorder(failed ? Color.ghost.destructive.opacity(0.4) : Color.ghost.border))
        .task(id: polls ? ChatAgents.stateWord(agent.state) : (open && active ? "once" : "")) { await readWhileOpen(running: polls) }
    }

    /// The state in words, the model and how long it has run. A tab out of sight draws no clock.
    @ViewBuilder private func meta(_ agent: Subagent) -> some View {
        if active, agent.state == .running {
            EverySecond { line($0) }
        } else {
            line(.now)
        }
    }

    private func line(_ now: Date) -> some View {
        let agent = heard.agent
        return HStack(spacing: 0) {
            Text(ChatAgents.stateWord(agent.state)).fontWeight(.medium).foregroundStyle(tint)
            Text(verbatim: ([agent.model.map(ChatText.modelLabel), ChatText.duration(ms: heard.elapsed(at: now))].compactMap { $0 }.filter { !$0.isEmpty }.map { " \u{00B7} " + $0 }).joined())
                .foregroundStyle(ChatStyle.muted)
        }
        .font(ChatStyle.small).monospacedDigit().lineLimit(1)
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 0.75 * Self.rem) {
            if let detail {
                if detail.steps.isEmpty {
                    Text("No steps yet.").font(ChatStyle.small).foregroundStyle(ChatStyle.muted)
                } else {
                    HuggingScroll(maxHeight: 14 * Self.rem) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(detail.steps.enumerated()), id: \.offset) { _, step in
                                // The page's step is a 1.25rem line with 0.125rem above and below, so rows sit 1.5rem apart.
                                HStack(alignment: .firstTextBaseline, spacing: 0.5 * Self.rem) {
                                    Text(step.at.map { $0.formatted(.dateTime.hour().minute().second()) } ?? "").font(ChatStyle.small).monospacedDigit().foregroundStyle(ChatStyle.muted)
                                    Text(verbatim: step.label)
                                        .font(step.kind == .tool ? ChatStyle.monoSmall : Font.geist(13 * GhostMetrics.current.scale))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(minHeight: 1.25 * Self.rem, alignment: .top)
                                .padding(.vertical, 0.125 * Self.rem)
                            }
                        }
                    }
                    .accessibilityLabel("Recent steps")
                }
                if !detail.reply.isEmpty {
                    HuggingScroll(maxHeight: 18 * Self.rem) {
                        MarkdownView(blocks: ChatMarkdown.parse(detail.reply, fileLinks: model.chat.fileLinks), face: Self.touch ? ChatStyle.smallFace : GhostFace.sans(0.8125 * Self.rem, relativeTo: .caption))
                            .textSelection(.enabled)
                            .padding(.horizontal, 0.75 * Self.rem).padding(.vertical, 0.5 * Self.rem)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(Color.ghost.background, in: GhostCorner(Self.replyRadius))
                    .overlay(GhostCorner(Self.replyRadius).strokeBorder(ChatStyle.border))
                    .accessibilityLabel("Reply of \(heard.agent.description.isEmpty ? heard.agent.type : heard.agent.description)")
                }
                if !problem.isEmpty { Text(verbatim: "Could not refresh: \(problem)").font(ChatStyle.small).foregroundStyle(ChatStyle.removed) }
            } else if !problem.isEmpty {
                Text(verbatim: "Could not load this subagent: \(problem)").font(ChatStyle.small).foregroundStyle(ChatStyle.removed)
            } else {
                Text("Loading").font(ChatStyle.small).foregroundStyle(ChatStyle.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Reads the detail when the card opens, then every few seconds while the subagent runs. A change of state restarts it, and closing the card or putting its tab away ends it.
    private func readWhileOpen(running: Bool) async {
        guard open, active else { return }
        repeat {
            do {
                let read = try await model.chat.client.subagentDetail(sessionID: model.chat.sessionID, agentID: heard.id)
                if Task.isCancelled { return }
                detail = read
                problem = ""
            } catch {
                if Task.isCancelled { return }
                problem = error.localizedDescription
            }
            guard running else { return }
            try? await Task.sleep(for: .seconds(Self.pollSeconds))
        } while !Task.isCancelled
    }

    /// The lamp each state shows. A stopped subagent has none, since nothing is happening and nothing is known to have gone wrong.
    static func lamp(_ state: Subagent.State) -> String? {
        switch state {
        case .running: "working"
        case .done: "done"
        case .failed: "failed"
        case .stopped, .other: nil
        }
    }
}
