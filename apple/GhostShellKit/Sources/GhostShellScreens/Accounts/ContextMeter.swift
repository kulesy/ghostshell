import GhostShellKit
import SwiftUI

/// The ring that shows how full the chat's context window is, with the breakdown and the plan usage in a popover. It sits at the right end of the
/// composer's bottom row, as on the page.
public struct ContextMeter: View {
    let sessionID: String

    public init(sessionID: String) { self.sessionID = sessionID }

    public var body: some View {
        MeterBody(sessionID: sessionID).id(sessionID)
    }
}

private struct MeterBody: View {
    @Environment(AppModel.self) private var model
    let sessionID: String
    @State private var state = ContextState()
    @State private var open = false

    #if os(macOS)
    /// The page's icon-sm button, 2rem square.
    private static let side = 2 * GhostMetrics.current.rem
    #endif
    /// The popover opens above the box. iOS reads the edge as the way the arrow points, so a phone's popover needs the opposite one.
    #if os(iOS)
    private static let edge = Edge.bottom
    #else
    private static let edge = Edge.top
    #endif

    /// What the chosen chat's row says, which is when its figure may have moved.
    private struct Trigger: Hashable {
        var visible: Bool
        var rowState: SessionState?
        var dot: SessionDot?
        var activity: Date?
    }

    private var trigger: Trigger {
        let row = model.rows.first { $0.id == sessionID }
        return Trigger(visible: model.visible, rowState: row?.state, dot: row?.dot, activity: row?.lastActivityAt)
    }

    private struct FullAsk: Hashable {
        var ask: Bool
        var total: Int?
    }

    private var fullAsk: FullAsk {
        FullAsk(ask: shouldAskFull(open: open, figure: state.figure, failedAt: state.failedAt), total: state.figure?.total)
    }

    var body: some View {
        Group {
            if hasFigure(state.figure), let figure = state.figure {
                let r = readout(figure)
                Button { open.toggle() } label: { boxed(face(r)) }
                    .buttonStyle(.plain)
                    .help(r.tip)
                    .accessibilityLabel(r.label)
                    .popover(isPresented: $open, arrowEdge: Self.edge) { ContextPopover(figure: figure, readout: r, state: state, reload: reload).presentationCompactAdaptation(.popover) }
            } else {
                // The tasks below hang on this view, so it stays in the row and takes no room.
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
        .task(id: trigger) {
            guard model.visible, let client = model.client else { return }
            await state.refresh(client, sessionID: sessionID, detail: .summary)
        }
        // Keyed on the total, not the row, so a chat that is working does not cancel the count in flight.
        .task(id: fullAsk) {
            guard fullAsk.ask, let client = model.client else { return }
            await state.refresh(client, sessionID: sessionID, detail: .full, throttled: false)
        }
        .task(id: open) {
            guard open, let client = model.client else { return }
            await state.loadPlan(client, sessionID: sessionID)
        }
        .task(id: open) {
            guard open, let client = model.client else { return }
            await state.loadMcp(client, sessionID: sessionID)
        }
        .onChange(of: open) { _, now in if !now { state.close() } }
    }

    /// Starts apart from the popover, so a reload goes on if it is closed.
    private func reload(_ name: String) {
        guard let client = model.client else { return }
        Task { await state.reload(name, client: client, sessionID: sessionID) }
    }

    @ViewBuilder private func face(_ r: ContextReadout) -> some View {
        if let fill = r.fill {
            Ring(fill: fill, warning: r.warning)
        } else if let text = r.text {
            Text(text).font(.caption).monospacedDigit().foregroundStyle(r.warning ? Color.orange : Ink.quiet)
        }
    }

    @ViewBuilder private func boxed(_ face: some View) -> some View {
        #if os(macOS)
        face.frame(minWidth: Self.side, minHeight: Self.side)
            .background(open ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
            .contentShape(Rectangle())
        #else
        face.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #endif
    }
}

/// The ink of the ring and the text beside it: the page's muted foreground on the Mac, the system's secondary on the iPhone.
private enum Ink {
    #if os(macOS)
    static let quiet = Color.ghost.mutedForeground
    static let track = AnyShapeStyle(Color.ghost.mutedForeground.opacity(0.25))
    #else
    static let quiet = Color.secondary
    static let track = AnyShapeStyle(.quaternary)
    #endif
}

/// The arc starts at 12 o'clock and runs clockwise. A ring with nothing in it draws no arc, because a round cap would still leave a dot.
private struct Ring: View {
    // The page draws a radius of 7 and a 2.25 line in a 20 unit box at 16px.
    private static let line: CGFloat = macOr(1.8, 2.25)
    let fill: Double
    let warning: Bool

    var body: some View {
        ZStack {
            Circle().stroke(Ink.track, lineWidth: Self.line)
            if fill > 0 {
                Circle().trim(from: 0, to: fill / 100)
                    .stroke(warning ? Color.orange : Ink.quiet, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(macOr(2.4, 1.5))
        .frame(width: 16, height: 16)
    }
}

private struct ContextPopover: View {
    let figure: ContextFigure
    let readout: ContextReadout
    let state: ContextState
    let reload: (String) -> Void

    /// The page caps its card to the room and scrolls. ViewThatFits keeps the phone's popover at the card's own height until it won't fit.
    /// A Mac popover proposes no height, so ViewThatFits would pick the scroll view and cut the card short there.
    var body: some View {
        #if os(iOS)
        ViewThatFits(in: .vertical) {
            card
            ScrollView { card }
        }
        #else
        card
        #endif
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Context").font(.headline)
                Spacer(minLength: 12)
                Text(readout.size).font(.callout).foregroundStyle(.secondary)
            }
            if let fill = readout.fill { gauge(fill) }
            if let line = readout.line { Text(line).font(.callout).foregroundStyle(readout.warning ? Color.orange : Color.secondary) }
            parts
            // The page lists the servers before the plan.
            mcpSection
            let rows = planRows(state.plan?.limits)
            if !rows.isEmpty {
                Self.title(state.plan?.account.map { "Plan usage, \($0)" } ?? "Plan usage")
                PlanBars(rows: rows)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func gauge(_ fill: Double) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(readout.warning ? Color.orange : Color.accentColor).frame(width: box.size.width * fill / 100)
                if let tick = readout.tick {
                    Rectangle().fill(.secondary).frame(width: 1.5, height: 10).offset(x: box.size.width * tick / 100 - 0.75)
                }
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Context used")
        .accessibilityValue(readout.exact)
    }

    @ViewBuilder private var parts: some View {
        if figure.source != .process {
            VStack(alignment: .leading, spacing: 6) {
                Text("From the transcript, as of Claude's last reply. The breakdown shows while GhostShell runs this chat.")
                if figure.window == nil { Text("GhostShell learns this model's window the next time it runs a chat set to it.") }
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if figure.categories != nil {
            let table = contextParts(figure)
            VStack(spacing: 3) {
                ForEach(table.used) { row in line(row) }
                if !table.rest.isEmpty {
                    Divider().padding(.vertical, 2)
                    ForEach(table.rest) { row in line(row) }
                }
            }
        } else if state.failedAt == figure.total {
            Text("The parts could not be counted.").font(.caption).foregroundStyle(.secondary)
        } else {
            ContextSkeleton()
        }
    }

    /// The chat's MCP servers, each with its state in words and a button that reloads it. A chat with no process lists none.
    @ViewBuilder private var mcpSection: some View {
        if hasMcp(state.mcp), let mcp = state.mcp {
            Self.title("MCP servers")
            if mcp.running {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(mcpRows(mcp.servers)) { row in server(row) }
                }
            } else {
                Text("This chat is not running. Its servers load fresh when it next starts.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func server(_ row: McpRow) -> some View {
        let words = state.problem?.name == row.name ? state.problem?.text : row.error
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.name).font(.callout)
                    HStack(spacing: 5) {
                        Circle().fill(Self.tint(row.tone)).frame(width: 7, height: 7)
                        Text(row.state).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if row.reloadable {
                    Button { reload(row.name) } label: {
                        if state.reloading == row.name {
                            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Reloading") }
                        } else {
                            Text("Reload")
                        }
                    }
                    .buttonStyle(.ghost(.outline, size: .xs))
                    .disabled(state.reloading != nil)
                    .accessibilityLabel("Reload \(row.name)")
                }
            }
            if let words { Text(verbatim: words).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// The page's `.context-mcp-title` and `.context-plan-title`: small, medium and muted.
    /// With the stack's spacing, its top padding makes the page's 1.25rem gap above the section, which has no rule.
    private static func title(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.top, 10).accessibilityAddTraits(.isHeader)
    }

    private static func tint(_ tone: McpRow.Tone) -> Color {
        switch tone {
        case .ok: .green
        case .wait: .orange
        case .problem: .red
        case .idle: .secondary
        }
    }

    private func line(_ row: ContextRow) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(row.name).font(.callout)
            Spacer(minLength: 8)
            Text(row.size).font(.callout).monospacedDigit()
            Text(row.share).font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Bars in place of the parts while they are counted, the page's nine at its widths, pulsing between full and half strength over two seconds.
private struct ContextSkeleton: View {
    private static let widths: [CGFloat] = [92, 74, 83, 58, 68, 46, 62, 80, 54]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.widths.enumerated()), id: \.offset) { _, width in
                GeometryReader { box in
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: box.size.width * width / 100)
                }
                .frame(height: 14)
            }
        }
        .opacity(dim ? 0.5 : 1)
        .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: dim)
        .onAppear { dim = !reduceMotion }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Counting what fills the window")
        .accessibilityIdentifier("context-skeleton")
    }
}
