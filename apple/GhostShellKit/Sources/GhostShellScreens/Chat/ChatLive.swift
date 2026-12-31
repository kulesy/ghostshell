import GhostShellKit
import SwiftUI

/// What is being written right now: Claude's thinking, the reply so far, and the line that says what it is doing. It is the only view that reads
/// the streamed text, so a word arriving draws this and nothing else.
struct LiveArea: View {
    @Environment(ChatModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let think = model.think {
                ThinkRow(key: "live-think", name: think.done ? "Thought" : "Thinking", text: think.text, open: think.done ? model.opened.contains("live-think") : true, toggles: think.done)
                    // The page's margin-inline of -0.5rem puts the words flush with the thread.
                    .padding(.horizontal, -8 * GhostMetrics.current.scale)
                    .padding(.top, ChatStyle.liveGap)
            }
            if !model.live.isEmpty {
                MarkdownView(blocks: ChatMarkdown.parse(model.live, fileLinks: model.chat.fileLinks), linkBadges: true)
                    .selectableMarkdown()
                    // NOTE: [15 Nov 2026] EK - A label put straight on selectable text loops forever when an accessibility client reads it on macOS 27.
                    // The container takes the label instead. See https://github.com/kulesy/ghostshell/issues/133.
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Claude is writing")
                    .padding(.top, ChatStyle.rowGap)
            }
            if let hold = model.widgetHold { WidgetWaitCard(hold: hold).id(hold.id).padding(.top, ChatStyle.rowGap) }
            if model.turn != .none { WorkingLine().padding(.top, ChatStyle.liveGap) }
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

/// "12s · 1.2k tokens · Reading a file", counted from when the turn began.
private struct WorkingLine: View {
    @Environment(ChatModel.self) private var model

    var body: some View {
        let outside = model.turn == .outside
        let work = outside ? model.outside : model.work
        let since = outside ? model.outsideStart : model.turnStart
        HStack(spacing: 8) {
            ShellSpin(size: GhostMetrics.current.rem).foregroundStyle(Color.ghost.foreground)
            EverySecond { now in
                Text(Self.text(work: work, since: since, now: now, connectors: model.chat.session.connectors))
            }
            .monospacedDigit().lineLimit(1).truncationMode(.tail)
        }
        .font(ChatStyle.body).foregroundStyle(.secondary)
        .cssLine(ChatStyle.bodyFace, ChatStyle.workingLine)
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
/// The page's Subagents panel at phone width: a titled sheet with a close button over the cards.
struct AgentSheet: View {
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
