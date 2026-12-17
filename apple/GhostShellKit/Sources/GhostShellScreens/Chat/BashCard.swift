import GhostShellKit
import SwiftUI

// NOTE: [15 Dec 2026] EK - This draws the page's `Block` in public/ui/bash.js, with `.bash*` in public/app.css. The page and this card both build one from
// a transcript item (with the run it came from, when the terminal still has it) or from a run the transcript does not hold yet.

/// A command run with `!`: the command, its output with the colours the program asked for, how it ended, and the actions that belong to it.
struct BashCard: View, Equatable {
    let command: String
    let chunks: [TerminalChunk]
    let run: TerminalRun?
    /// A run the transcript does not hold yet can be stopped from its card.
    let stoppable: Bool
    let chat: ChatContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chatToast) private var toast
    @State private var rendered: AnsiOutput?
    @State private var lastDraw: ContinuousClock.Instant?
    @State private var draws = 0
    @State private var shownDraw = 0

    nonisolated static func == (a: BashCard, b: BashCard) -> Bool {
        a.command == b.command && a.chunks == b.chunks && a.run == b.run && a.stoppable == b.stoppable
    }

    private static let lines = 200
    /// Output up to this size is drawn as the card is, so a card that replaces another has its output on its first frame.
    private static let small = 32 * 1024

    private let rem = GhostMetrics.current.rem
    private var live: Bool { run.map { $0.running && !$0.pending } ?? false }
    private var state: TerminalRules.RunState? { run.map(TerminalRules.runState) }
    private var hidden: Bool { TerminalRules.hasHiddenCharacters(command) }
    private var first: String { command.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? "" }

    private struct Stamp: Equatable {
        var revision: Int
        var chunks: Int
        var size: Int
    }

    private var stamp: Stamp { Stamp(revision: run?.revision ?? 0, chunks: chunks.count, size: chunks.reduce(0) { $0 + $1.text.utf8.count }) }

    var body: some View {
        let styler = AnsiStyler(colorScheme)
        let shape = GhostCorner(GhostMetrics.current.lg)
        let drawn: AnsiOutput? = chunks.isEmpty ? nil : (stamp.size <= Self.small ? TerminalAnsi.render(chunks, maxLines: Self.lines) : rendered)
        VStack(alignment: .leading, spacing: 0) {
            head
            if !chunks.isEmpty {
                rule
                output(drawn, styler)
            }
            if let run {
                if chunks.isEmpty { rule }
                foot(run, styler)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ghost.card, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(state == .failed ? styler.danger.opacity(0.4) : Color.ghost.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command \(first)")
        .task(id: stamp) { if stamp.size > Self.small { await draw() } }
    }

    private var rule: some View { Rectangle().fill(Color.ghost.border).frame(height: 1) }

    /// Draws at most once every 100 ms, so output that never pauses cannot starve the main thread, and the last change always draws.
    private func draw() async {
        if let lastDraw {
            let wait = Duration.milliseconds(100) - lastDraw.duration(to: .now)
            if wait > .zero { try? await Task.sleep(for: wait) }
        }
        guard !Task.isCancelled else { return }
        lastDraw = .now
        draws += 1
        let draw = draws
        let chunks = chunks
        let lines = Self.lines
        let out = await Task.detached(priority: .userInitiated) { TerminalAnsi.render(chunks, maxLines: lines) }.value
        // A later change cancels this task, and its output still shows, or a card that never pauses would stay blank.
        if draw > shownDraw {
            shownDraw = draw
            rendered = out
        }
    }

    // MARK: Parts

    /// The page's `.bash-head` sets the command in 13pt on 20pt lines, so a line is padded to sit in the middle of its 20pt.
    private var head: some View {
        let size = 0.8125 * rem
        let spacing = 1.25 * rem - size * 1.25
        let pad = 0.125 * rem + spacing / 2
        return HStack(alignment: .top, spacing: 0.5 * rem) {
            Text(verbatim: "!").foregroundStyle(Color.ghost.mutedForeground).padding(.vertical, pad).accessibilityHidden(true)
            Text(verbatim: command).foregroundStyle(Color.ghost.foreground).lineSpacing(spacing).textSelection(.enabled)
                .padding(.vertical, pad).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Self.toolGap) { tools }
        }
        .font(.geistMono(size))
        .padding(EdgeInsets(top: 0.25 * rem, leading: 0.75 * rem, bottom: 0.25 * rem, trailing: Self.toolEdge))
    }

    #if os(iOS)
    private static let toolGap: CGFloat = 0
    private static let toolEdge: CGFloat = 0
    #else
    private static let toolGap = 0.125 * GhostMetrics.current.rem
    private static let toolEdge = 0.25 * GhostMetrics.current.rem
    #endif

    @ViewBuilder private var tools: some View {
        if stoppable, live, let id = run?.id { tool("Stop command", icon: .square) { Task { await chat.terminal.stop(id) } } }
        if let run {
            tool("Open in terminal", icon: .terminal) {
                chat.terminalOpen = true
                chat.terminal.start()
                chat.terminal.show(run.key)
            }
        }
        tool("Copy command", icon: .copy) { toast?(ChatToast(text: ChatLinks.copy(command) ? "Command copied" : "Could not copy the command")) }
        if chat.terminalAvailable {
            tool(hidden ? "Run again, unavailable because the command holds hidden characters" : "Run again",
                 tip: hidden ? "This command holds hidden characters, so it cannot be run" : "Run again", icon: .play, off: hidden) {
                chat.runBlock(command, hidden: hidden)
            }
        }
    }

    /// The page's icon-xs button, 1.5rem square with a 12pt icon. A phone gives each one a 44pt cell, as the terminal's blocks do.
    private func tool(_ label: String, tip: String? = nil, icon: PageIconShape, off: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            #if os(iOS)
            PageIcon(icon, size: 0.75 * rem).frame(width: 44, height: 2 * rem).contentShape(Rectangle()).padding(.vertical, -0.25 * rem)
            #else
            PageIcon(icon, size: 0.75 * rem).frame(width: 1.5 * rem, height: 1.5 * rem).contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain).foregroundStyle(Color.ghost.foreground).opacity(off ? 0.5 : 1).allowsHitTesting(!off)
        .help(tip ?? label).accessibilityLabel(label)
    }

    private func output(_ drawn: AnsiOutput?, _ styler: AnsiStyler) -> some View {
        ScrollView(.vertical) {
            Text(drawn.map { Self.text($0, styler) } ?? styler.blank).lineSpacing(3.5).textSelection(.enabled)
                .foregroundStyle(Color.ghost.foreground)
                .padding(.horizontal, 0.75 * rem).padding(.vertical, 0.5 * rem)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 22 * rem - 1)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.ghost.muted)
        .accessibilityLabel("Output of \(first)")
    }

    /// The lines as one run of text with a newline between, so a selection across them copies as the terminal showed them.
    private static func text(_ out: AnsiOutput, _ styler: AnsiStyler) -> AttributedString {
        var all = AttributedString()
        var newline = AttributedString("\n")
        newline.font = ChatStyle.terminal
        if out.cut > 0 { all += styler.cut(out.cut) }
        for (n, line) in out.lines.enumerated() {
            if n > 0 || out.cut > 0 { all += newline }
            all += line.isEmpty ? styler.blank : styler.line(line)
        }
        return all
    }

    private func foot(_ run: TerminalRun, _ styler: AnsiStyler) -> some View {
        HStack(spacing: 0.5 * rem) {
            if state == .running { ChatLamp(state: "working").accessibilityHidden(true) }
            if live {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TerminalRules.runStanding(run, now: context.date.timeIntervalSince1970 * 1000))
                }
            } else {
                Text(TerminalRules.runStanding(run, now: 0))
            }
            Spacer(minLength: 0)
        }
        .font(.geist(0.75 * rem))
        .foregroundStyle(state == .failed ? AnyShapeStyle(styler.danger) : state == .running ? AnyShapeStyle(Color.ghost.foreground) : ChatStyle.muted)
        .frame(minHeight: rem)
        .padding(.horizontal, 0.75 * rem).padding(.vertical, 0.3125 * rem)
    }
}

extension PageIconShape {
    // NOTE: [15 Dec 2026] EK - Copied from `icons` in public/ui/menu.js, like the ones in PageIcon.swift.
    static let terminal = PageIconShape(paths: ["m4 17 6-6-6-6", "M12 19h8"])
    static let copy = PageIconShape(paths: ["M10 8h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2Z", "M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"])
    static let play = PageIconShape(paths: ["M6 3l14 9-14 9Z"])
    static let square = PageIconShape(paths: ["M6 6h12v12H6Z"])
}

/// A bash item of the transcript, with the run it came from when the terminal still has it, which gives it the output with its colours and how it ended.
struct BashItemView: View {
    @Environment(ChatModel.self) private var model
    let item: ChatItem
    let bash: BashRun

    var body: some View {
        let chat = model.chat
        let run = chat.terminalAvailable ? TerminalRules.runOfItem(chat.terminal.state.runs, command: bash.command, at: item.at) : nil
        let chunks: [TerminalChunk]? = run.flatMap { $0.running ? nil : $0.output }
        BashCard(command: bash.command, chunks: chunks ?? Self.chunks(bash), run: run, stoppable: false, chat: chat).equatable()
    }

    private static func chunks(_ bash: BashRun) -> [TerminalChunk] {
        (bash.stdout.isEmpty ? [] : [TerminalChunk(stream: "out", text: bash.stdout)]) + (bash.stderr.isEmpty ? [] : [TerminalChunk(stream: "err", text: bash.stderr)])
    }
}

/// The `!` runs the transcript does not hold yet, drawn after it with their output as it arrives. The transcript's own card takes the run's place with nothing changing.
struct BashLiveCards: View {
    @Environment(ChatModel.self) private var model

    var body: some View {
        let chat = model.chat
        let runs = chat.terminalAvailable ? chat.terminal.state.runs : []
        let shown = runs.contains { $0.source == TerminalSource.bang.rawValue }
            ? TerminalRules.pendingBangs(runs: runs, items: model.rows.flatMap(\.items), hasEarlier: model.hasEarlier) : []
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(shown, id: \.key) { run in
                    BashCard(command: run.command, chunks: run.output, run: run, stoppable: true, chat: chat).equatable()
                }
            }
            .padding(.top, 20)
        }
    }
}
