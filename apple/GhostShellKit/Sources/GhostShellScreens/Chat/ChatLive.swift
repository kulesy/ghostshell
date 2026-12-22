import GhostShellKit
import SwiftUI

/// What is being written right now: Claude's thinking, the reply so far, and the line that says what it is doing. It is the only view that reads
/// the streamed text, so a word arriving draws this and nothing else.
struct LiveArea: View {
    @Environment(ChatModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let think = model.think { LiveThink(think: think, open: think.done ? model.opened.contains("live-think") : true) }
            if !model.live.isEmpty {
                MarkdownView(blocks: ChatMarkdown.parse(model.live, fileLinks: model.chat.fileLinks), linkBadges: true)
                    .selectableMarkdown()
                    // NOTE: [15 Nov 2026] EK - A label put straight on selectable text loops forever when an accessibility client reads it on macOS 27.
                    // The container takes the label instead. See https://github.com/kulesy/ghostshell/issues/133.
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Claude is writing")
            }
            if let hold = model.widgetHold { WidgetWaitCard(hold: hold).id(hold.id) }
            if model.turn != .none { WorkingLine() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The phrases are for the eye, so a screen reader hears one line when the place appears, as the page's status line does.
        .onChange(of: model.widgetHold != nil) { _, held in
            if held { AccessibilityNotification.Announcement(WidgetWait.defaultText).post() }
        }
    }
}

/// The place held for a widget while Claude writes it, as the page's `.widget-wait`: the call's phrases in turn, and a sheen sweeping across the card.
private struct WidgetWaitCard: View {
    let hold: WidgetWait.Hold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0

    private var calm: Bool { !reduceMotion && !LiveMotion.still }

    var body: some View {
        let rem = GhostMetrics.current.rem
        let shape = GhostCorner(GhostMetrics.current.xl)
        Text(verbatim: WidgetWait.text(loading: hold.loading, step: step))
            .id(step)
            .transition(.asymmetric(insertion: calm ? .opacity : .identity, removal: .identity))
            .font(ChatStyle.body).foregroundStyle(ChatStyle.muted).multilineTextAlignment(.center)
            .padding(1.5 * rem)
            .frame(maxWidth: .infinity, minHeight: 9 * rem)
            .background {
                ZStack {
                    Rectangle().fill(ChatStyle.card)
                    if calm { Sheen() }
                }
                .clipShape(shape)
            }
            .overlay(shape.strokeBorder(ChatStyle.border))
            .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
            .animation(.timingCurve(0.25, 1, 0.5, 1, duration: 0.26), value: step)
            .accessibilityLabel(Text(verbatim: WidgetWait.defaultText))
            .task(id: hold.loading.count > 1) {
                guard hold.loading.count > 1, !LiveMotion.still else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(WidgetWait.rotateMs))
                    if Task.isCancelled { return }
                    step += 1
                }
            }
    }
}

private struct Sheen: View {
    var body: some View {
        TimelineView(.animation) { context in
            GeometryReader { geo in
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: Color.ghost.accent, location: 0.5), .init(color: .clear, location: 0.65)],
                               startPoint: UnitPoint(x: 0.0075, y: 0.413), endPoint: UnitPoint(x: 0.9925, y: 0.587))
                    .offset(x: WidgetWait.sheenOffset(at: context.date.timeIntervalSinceReferenceDate) * geo.size.width)
            }
        }
    }
}

private struct LiveThink: View {
    @Environment(ChatModel.self) private var model
    let think: ChatThink
    let open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { if think.done { model.toggle("live-think") } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                    Text(think.done ? "Thought" : "Thinking").fontWeight(.medium)
                    Text(verbatim: ChatText.preview(think.text)).lineLimit(1).truncationMode(.tail)
                }
                .font(ChatStyle.small).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                MarkdownView(blocks: ChatMarkdown.parse(think.text, fileLinks: model.chat.fileLinks), face: ChatStyle.smallFace)
                    .foregroundStyle(.secondary).selectable()
                    .padding(.leading, 26).padding(.trailing, 8)
            }
        }
    }
}

/// "12s · 1.2k tokens · Reading a file", counted from when the turn began.
private struct WorkingLine: View {
    @Environment(ChatModel.self) private var model

    var body: some View {
        let outside = model.turn == .outside
        let work = outside ? model.outside : model.work
        let since = outside ? model.outsideStart : model.turnStart
        HStack(spacing: 8) {
            Spinner()
            EverySecond { now in
                Text(Self.text(work: work, since: since, now: now, connectors: model.chat.session.connectors))
            }
            .monospacedDigit().lineLimit(1).truncationMode(.tail)
        }
        .font(ChatStyle.body).foregroundStyle(.secondary)
        .help(outside ? "Another app runs this chat, so GhostShell reads the time and tokens from its transcript. They move when a step is saved."
              : "Time since the turn began, and the tokens in the replies Claude has finished this turn. The count moves when a reply ends, not while it is written.")
        .accessibilityElement(children: .combine)
    }

    static func text(work: ChatWork?, since: Date?, now: Date, connectors: [String: String]) -> String {
        var parts: [String] = []
        if let work, let since { parts.append(ChatText.duration(ms: Int(now.timeIntervalSince(since) * 1000))); if work.tokens > 0 { parts.append("\(ChatText.tokenCount(work.tokens)) tokens") } }
        parts.append(ChatFold.doingNow(work, connectors: connectors))
        return parts.joined(separator: " · ")
    }
}

#if os(iOS)
/// The subagents the session has started: a line that counts them, and the page's cards in a sheet when it is tapped. The Mac keeps them behind a button in the chat's head.
struct AgentStrip: View {
    @Environment(ChatModel.self) private var model
    @State private var open = false

    var body: some View {
        let agents = model.agents
        if !agents.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button { open.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                        Text("Subagents").fontWeight(.medium)
                        Text(ChatAgents.summaryLine(agents)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .font(ChatStyle.small)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("agent-strip")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .sheet(isPresented: $open) { AgentSheet() }
        }
    }
}

/// The page's Subagents panel at phone width: a titled sheet with a close button over the cards.
private struct AgentSheet: View {
    @Environment(ChatModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                AgentCards(agents: model.agents).padding(.horizontal, 16).padding(.vertical, 12)
            }
            .navigationTitle("Subagents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly) }
            }
        }
        .presentationDetents([.large])
    }
}
#endif

/// Running subagents first, then the finished ones, each with its state and how long it has run.
struct AgentList: View {
    let agents: [HeardAgent]

    var body: some View {
        let (running, finished) = ChatAgents.parts(agents)
        EverySecond { now in
            VStack(alignment: .leading, spacing: 4) {
                ForEach(running + finished) { heard in AgentLine(heard: heard, now: now) }
            }
        }
    }
}

private struct AgentLine: View {
    let heard: HeardAgent
    let now: Date

    var body: some View {
        let agent = heard.agent
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(color(agent.state)).frame(width: 7, height: 7)
            Text(verbatim: agent.type.isEmpty ? "Agent" : agent.type).fontWeight(.medium)
            Text(verbatim: agent.description).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Text(ChatAgents.stateWord(agent.state)).foregroundStyle(.secondary)
            Text(ChatText.duration(ms: heard.elapsed(at: now))).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(ChatStyle.small)
        .accessibilityElement(children: .combine)
    }

    private func color(_ state: Subagent.State) -> Color {
        switch state {
        case .running: .green
        case .done: .secondary
        case .stopped: .orange
        case .failed: .red
        case .other: .secondary
        }
    }
}
