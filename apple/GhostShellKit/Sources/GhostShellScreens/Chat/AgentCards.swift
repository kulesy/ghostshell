#if os(iOS)
import GhostShellKit
import SwiftUI

// Ported from SubagentsTab in public/ui/subagents.js and the `.agent` rules of public/group.css. Change them together.
// The Mac keeps one line for each subagent in the chat head's popover. See https://github.com/kulesy/ghostshell/issues/220 for that gap.

/// The page's subagent cards: the running ones, then a fold of the finished ones. Each card opens to the subagent's recent steps and, once it has ended, its reply.
struct AgentCards: View {
    let agents: [HeardAgent]
    @State private var opened: Set<String> = []
    @State private var foldOpen = false

    var body: some View {
        let (running, finished) = ChatAgents.parts(agents)
        VStack(alignment: .leading, spacing: 12) {
            if !running.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Running (\(running.count))").font(ChatStyle.body).fontWeight(.medium)
                    cards(running)
                }
            }
            if !finished.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button { foldOpen.toggle() } label: {
                        HStack {
                            Text(verbatim: "Finished (\(finished.count))").fontWeight(.medium)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(foldOpen ? 90 : 0)).foregroundStyle(ChatStyle.muted)
                        }
                        .font(ChatStyle.body)
                        .frame(minHeight: GhostMetrics.current.target)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(foldOpen ? "expanded" : "collapsed")
                    .accessibilityIdentifier("agents-finished")
                    if foldOpen { cards(finished) }
                }
            }
        }
        // A card that was open and has just finished moves to the fold, which opens for it so it does not vanish from under the reader.
        .onChange(of: running.map(\.id)) { was, now in
            if !opened.isDisjoint(with: Set(was).subtracting(now)) { foldOpen = true }
        }
    }

    private func cards(_ list: [HeardAgent]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(list) { heard in
                AgentCard(heard: heard, open: opened.contains(heard.id)) {
                    if opened.contains(heard.id) { opened.remove(heard.id) } else { opened.insert(heard.id) }
                }
            }
        }
    }
}

private struct AgentCard: View {
    @Environment(ChatModel.self) private var model
    let heard: HeardAgent
    let open: Bool
    let toggle: () -> Void
    @State private var detail: SubagentDetail?
    @State private var problem = ""

    /// How often an open subagent that is still running is read again, as on the page.
    private static let pollSeconds = 3.0

    private var failed: Bool { heard.agent.state == .failed }
    private var tint: Color { failed ? Color.ghost.destructive : Color.ghost.foreground }
    /// The page's `--radius-xl` as the phone draws it, 11, where the 4 in `ChatStyle.radiusCard` is the fallback used when the corner shape is unsupported.
    private var shape: GhostCorner { GhostCorner(11) }

    var body: some View {
        let agent = heard.agent
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(verbatim: agent.type.isEmpty ? "Agent" : agent.type)
                            .font(ChatStyle.chipFont).lineLimit(1).truncationMode(.tail)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .overlay(Capsule().strokeBorder(ChatStyle.border))
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(ChatStyle.muted)
                    }
                    Text(verbatim: agent.description.isEmpty ? (agent.type.isEmpty ? "Subagent" : agent.type) : agent.description)
                        .font(Font.geist(15 * GhostMetrics.current.scale, weight: .semibold)).lineLimit(open ? nil : 2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    meta(agent)
                    if let action = agent.action, !action.isEmpty {
                        HStack(spacing: 8) {
                            ChatLamp(state: Self.lamp(agent.state))
                            Text(verbatim: action).font(Font.geist(13 * GhostMetrics.current.scale)).foregroundStyle(failed ? tint : Color.ghost.foreground).lineLimit(1).truncationMode(.tail)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "expanded" : "collapsed")
            .accessibilityIdentifier("agent-card")
            if open {
                Divider().overlay(Color.ghost.border)
                details.padding(12)
            }
        }
        .background { ZStack { shape.fill(Color.ghost.background); shape.fill(Color.ghost.muted.opacity(0.55)) } }
        .overlay(shape.strokeBorder(failed ? Color.ghost.destructive.opacity(0.4) : Color.ghost.border))
        .task(id: open ? ChatAgents.stateWord(agent.state) : "") { await readWhileOpen(running: agent.state == .running) }
    }

    /// The state in words, the model and how long it has run.
    private func meta(_ agent: Subagent) -> some View {
        EverySecond { now in
            HStack(spacing: 0) {
                Text(ChatAgents.stateWord(agent.state)).fontWeight(.medium).foregroundStyle(tint)
                Text(verbatim: ([agent.model.map(ChatText.modelLabel), ChatText.duration(ms: heard.elapsed(at: now))].compactMap { $0 }.filter { !$0.isEmpty }.map { " · " + $0 }).joined())
                    .foregroundStyle(ChatStyle.muted)
            }
            .font(ChatStyle.small).monospacedDigit().lineLimit(1)
        }
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let detail {
                if detail.steps.isEmpty {
                    Text("No steps yet.").font(ChatStyle.small).foregroundStyle(ChatStyle.muted)
                } else {
                    HuggingScroll(maxHeight: 14 * GhostMetrics.current.rem) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(detail.steps.enumerated()), id: \.offset) { _, step in
                                // The page's step is a 1.25rem line with 0.125rem above and below, so rows sit 1.5rem apart.
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(step.at.map { $0.formatted(.dateTime.hour().minute().second()) } ?? "").font(ChatStyle.small).monospacedDigit().foregroundStyle(ChatStyle.muted)
                                    Text(verbatim: step.label)
                                        .font(step.kind == .tool ? ChatStyle.monoSmall : Font.geist(13 * GhostMetrics.current.scale))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(minHeight: 1.25 * GhostMetrics.current.rem, alignment: .top)
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .accessibilityLabel("Recent steps")
                }
                if !detail.reply.isEmpty {
                    HuggingScroll(maxHeight: 18 * GhostMetrics.current.rem) {
                        MarkdownView(blocks: ChatMarkdown.parse(detail.reply, fileLinks: model.chat.fileLinks), face: ChatStyle.smallFace)
                            .textSelection(.enabled)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(Color.ghost.background, in: GhostCorner(ChatStyle.radiusInner))
                    .overlay(GhostCorner(ChatStyle.radiusInner).strokeBorder(ChatStyle.border))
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

    /// Reads the detail when the card opens, then every few seconds while the subagent runs. A change of state restarts it, and closing the card ends it.
    private func readWhileOpen(running: Bool) async {
        guard open else { return }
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
#endif
