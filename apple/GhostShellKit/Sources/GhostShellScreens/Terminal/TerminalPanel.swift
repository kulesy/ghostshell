import GhostShellKit
import SwiftUI

extension ChatContext {
    /// This chat's terminal, made on first use.
    var terminal: TerminalStore { store(TerminalStore.self) { TerminalStore(chat: self) } }
}

private struct ScrollMetrics: Equatable, Sendable {
    var gap: CGFloat = 0
    var content: CGFloat = 0
    var container: CGFloat = 0
}

/// The terminal: the commands run for this chat as blocks with their output, and the line that runs the next one. On the Mac it is a tab of the side panel.
struct TerminalPanel: View {
    let chat: ChatContext
    private let store: TerminalStore
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var pinned = true
    @AccessibilityFocusState private var focusedRun: String?

    init(chat: ChatContext) {
        self.chat = chat
        store = chat.terminal
    }

    private var state: TerminalState { store.state }

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            header
            #endif
            runs
            if !state.error.isEmpty { errorLine }
            TerminalInput(chat: chat, store: store)
        }
        #if os(iOS)
        .background(.background)
        #endif
        .task { store.start() }
        .onChange(of: state.announceCount) { AccessibilityNotification.Announcement(state.announce).post() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Terminal")
    }

    // MARK: Parts

    #if os(iOS)
    /// The page's panel head: the Terminal tab, then clear and close. A phone draws it over the chat's own header, and the Mac's side panel draws its own.
    private var header: some View {
        PanelHead(tabs: [.terminal], selected: PanelTab.terminal.id, close: { chat.terminalOpen = false }) {
            PanelHeadButton(label: "Clear finished commands", symbol: "trash", shape: .trash) { Task { await store.clear() } }
                .disabled(state.runs.allSatisfy(\.running))
        }
    }
    #endif

    /// The phone keeps the list while it is empty: a scroll view made with a long run already in it cuts the end off that run there. The Mac swaps the note
    /// in, because the app stopped answering the Mac shots with the note inside its scroll view.
    @ViewBuilder private var runs: some View {
        #if os(iOS)
        list
        #else
        if state.runs.isEmpty { emptyNote } else { list }
        #endif
    }

    /// The page's `.term-empty`. Never an overlay: an AppKit scroll view draws over one, which left the panel blank on the Mac.
    private var emptyNote: some View {
        Text(state.ready ? "Commands start in \(TerminalRules.inHome(state.cwd, home: state.home)). Type one below, or press Run on a code block in the chat."
             : "Connecting to the terminal")
            .font(.geist(0.8125 * GhostMetrics.current.rem)).lineSpacing(3).foregroundStyle(ChatStyle.muted).multilineTextAlignment(.center)
            .frame(maxWidth: 20 * GhostMetrics.current.rem).padding(GhostMetrics.current.rem)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            if state.runs.isEmpty { emptyNote.containerRelativeFrame([.horizontal, .vertical]) } else {
                // Not lazy: a lazy stack estimates the rows it has not drawn from the ones it has, and a first run thousands of lines tall skews that estimate.
                VStack(spacing: 0.75 * GhostMetrics.current.rem) {
                    ForEach(state.runs, id: \.key) { run in
                        TerminalRunBlock(run: run, home: state.home, store: store).equatable()
                            .accessibilityFocused($focusedRun, equals: run.key)
                    }
                }
                .scrollTargetLayout()
                .padding(0.75 * GhostMetrics.current.rem)
            }
        }
        .scrollPosition($position)
        .task(id: store.goTo) { await goToRun() }
        .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
            ScrollMetrics(gap: geometry.contentSize.height - geometry.visibleRect.maxY, content: geometry.contentSize.height,
                          container: geometry.containerSize.height)
        } action: { old, new in
            if new.content != old.content || new.container != old.container {
                if pinned { position.scrollTo(edge: .bottom) }
            } else {
                pinned = new.gap <= 40
            }
        }
        .accessibilityLabel("Terminal output")
    }

    private static let errorFace = GhostFace.sans(0.8125 * GhostMetrics.current.rem)

    /// Scrolls to the run a bash card asked for, once the panel has it. A panel that was only just opened is still reading its runs.
    private func goToRun() async {
        guard let goTo = store.goTo else { return }
        defer { if store.goTo == goTo { store.shown() } }
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if state.runs.contains(where: { $0.key == goTo.key }) {
                pinned = false
                position.scrollTo(id: goTo.key)
                focusedRun = goTo.key
                break
            }
        }
    }

    private var errorLine: some View {
        let rem = GhostMetrics.current.rem
        return HStack(alignment: .top, spacing: 0.5 * rem) {
            Text(state.error).font(Self.errorFace.font).textSelection(.enabled).cssLine(Self.errorFace, 1.25 * rem).padding(.vertical, 0.125 * rem)
            Spacer(minLength: 0)
            Button { store.report("") } label: { PageIcon(.x, size: 0.75 * rem).frame(width: 1.5 * rem, height: 1.5 * rem).phoneIconTouch().contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .foregroundStyle(Color.ghost.destructive)
        .padding(EdgeInsets(top: 0.375 * rem, leading: 0.75 * rem, bottom: 0.375 * rem, trailing: 0.375 * rem))
        .padding(1)
        .overlay(GhostCorner(GhostMetrics.current.lg).strokeBorder(Color.ghost.destructive.opacity(0.4)))
        .padding(.horizontal, 0.75 * GhostMetrics.current.rem).padding(.bottom, 0.5 * GhostMetrics.current.rem)
        .accessibilityElement(children: .combine)
    }
}

/// One command: what was run, its output and how it ended.
struct TerminalRunBlock: View, Equatable {
    let run: TerminalRun
    let home: String
    let store: TerminalStore
    @Environment(\.chatToast) private var toast
    @State private var rendered: AnsiOutput?
    @State private var lastDraw: ContinuousClock.Instant?
    @State private var drawnRevision = -1

    nonisolated static func == (a: TerminalRunBlock, b: TerminalRunBlock) -> Bool { a.run == b.run && a.home == b.home }

    private var live: Bool { run.running && !run.pending }
    private var state: TerminalRules.RunState { TerminalRules.runState(run) }

    private let rem = GhostMetrics.current.rem

    var body: some View {
        let shape = GhostCorner(GhostMetrics.current.lg)
        VStack(alignment: .leading, spacing: 0) {
            head
            if !run.output.isEmpty {
                rule
                Group {
                    if let rendered { AnsiLines(output: rendered).textSelection(.enabled) } else { Text(" ").font(ChatStyle.terminal).terminalLine() }
                }
                .padding(.horizontal, 0.75 * rem).padding(.vertical, 0.5 * rem)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ghost.muted, in: Rectangle())
            } else {
                rule
            }
            foot
        }
        .padding(1)
        .background(Color.ghost.card, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(state == .failed ? Color.ghost.destructive.opacity(0.4) : Color.ghost.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command \(run.command.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? "")")
        .task(id: run.revision) { await draw() }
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
        let chunks = run.output
        let revision = run.revision
        let out = await Task.detached(priority: .userInitiated) { TerminalAnsi.render(chunks, maxLines: 2000) }.value
        if revision >= drawnRevision {
            drawnRevision = revision
            rendered = out
        }
    }

    /// The page's copy toast. Outside a chat's toast card the panel's own line says it.
    private func copyOutput() {
        let copied = ChatLinks.copy(TerminalAnsi.plain(run.output))
        let words = copied ? "Output copied" : "Could not copy the output"
        if let toast {
            toast(ChatToast(text: words, problem: !copied))
            AccessibilityNotification.Announcement(words).post()
        } else { store.say(words) }
    }

    private static let headFace = GhostFace(family: GhostFonts.mono, size: 0.8125 * GhostMetrics.current.rem, weight: .regular, style: .body)

    private var head: some View {
        let folder = TerminalRules.folderOf(run.cwd, home: home)
        return HStack(alignment: .top, spacing: 0.5 * rem) {
            HStack(spacing: 0.375 * rem) {
                // The page caps the folder at 9rem, which is 18 characters of this face. A frame here would always fill the cap.
                Text(folder.count > 18 ? folder.prefix(17) + "…" : folder).lineLimit(1)
                    .help(TerminalRules.inHome(run.cwd, home: home))
                Text(run.source == "bang" ? "!" : "$").accessibilityHidden(true)
            }
            .cssLine(Self.headFace, 1.25 * rem).padding(.vertical, 0.125 * rem)
            .foregroundStyle(Color.ghost.mutedForeground)
            Text(run.command).foregroundStyle(Color.ghost.foreground).textSelection(.enabled)
                .cssLine(Self.headFace, 1.25 * rem).padding(.vertical, 0.125 * rem).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Self.toolGap) {
                if live { tool("Stop command", .square) { Task { if let id = run.id { await store.stop(id) } } } }
                if !run.output.isEmpty {
                    tool("Copy output", .copy) {
                        copyOutput()
                    }
                }
                if !run.running {
                    tool("Run again", .rotateCcw) {
                        Task { if let problem = await store.run(run.command, source: .panel) { store.report(problem) } }
                    }
                }
            }
        }
        .font(Self.headFace.font)
        .padding(EdgeInsets(top: 0.25 * rem, leading: 0.75 * rem, bottom: 0.25 * rem, trailing: Self.toolEdge))
    }

    #if os(iOS)
    private static let toolGap: CGFloat = 0
    private static let toolEdge: CGFloat = 0
    #else
    private static let toolGap = 0.125 * GhostMetrics.current.rem
    private static let toolEdge = 0.25 * GhostMetrics.current.rem
    #endif

    /// The page's icon-xs button, 1.5rem square. A phone gives each one a 44pt cell in the row and the head's own padding above and below, so no icon's
    /// touch area is covered by its neighbour, the output or the block's edge.
    private func tool(_ label: String, _ icon: PageIconShape, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            #if os(iOS)
            PageIcon(icon, size: 0.75 * rem).frame(width: 44, height: 2 * rem).contentShape(Rectangle()).padding(.vertical, -0.25 * rem)
            #else
            PageIcon(icon, size: 0.75 * rem).frame(width: 1.5 * rem, height: 1.5 * rem).contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain).foregroundStyle(Color.ghost.foreground).help(label).accessibilityLabel(label)
    }

    private static let footFace = GhostFace.sans(0.75 * GhostMetrics.current.rem)

    private var foot: some View {
        HStack(spacing: 0.5 * rem) {
            if live { ChatLamp(state: "working").accessibilityHidden(true) }
            if live {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TerminalRules.runStanding(run, now: context.date.timeIntervalSince1970 * 1000))
                }
            } else {
                Text(TerminalRules.runStanding(run, now: 0))
            }
            Spacer(minLength: 0)
        }
        .font(Self.footFace.font).cssLine(Self.footFace, rem)
        .foregroundStyle(state == .failed ? AnyShapeStyle(Color.ghost.destructive) : state == .running ? AnyShapeStyle(Color.ghost.foreground) : ChatStyle.muted)
        .padding(.horizontal, 0.75 * rem).padding(.vertical, 0.3125 * rem)
    }
}
