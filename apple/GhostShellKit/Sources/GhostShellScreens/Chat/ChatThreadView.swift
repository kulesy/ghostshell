import GhostShellKit
import SwiftUI

private struct ScrollMetrics: Equatable, Sendable {
    var gap: CGFloat = 0
    var top: CGFloat = 0
    var content: CGFloat = 0
    var container: CGFloat = 0
}

/// The depth of the thread's foot fade, kept out of the thread's own state so a scroll that changes it redraws only the fade.
@Observable @MainActor
private final class FootFade {
    var depth: CGFloat = 0
}

#if os(macOS)
/// Tells when the reader jumps to the thread's end by its scroll bar, whether dragged, clicked or set by accessibility.
private struct EndJumps: NSViewRepresentable {
    let near: CGFloat
    let landed: () -> Void

    func makeNSView(context: Context) -> Spot { Spot() }
    func updateNSView(_ view: Spot, context: Context) { (view.near, view.landed) = (near, landed) }

    final class Spot: NSView {
        var near: CGFloat = 0
        var landed: () -> Void = {}
        private var last = NSRect.zero
        private var dragging = false
        private var atEnd = false
        /// A layout that changes the rows' height can throw the thread to its end and back in the same turn. Only a move in a turn of its own is the reader's.
        private var resizing: Task<Void, Never>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard window != nil, let scroll = enclosingScrollView else { return }
            scroll.contentView.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            scroll.documentView?.postsFrameChangedNotifications = true
            center.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll.documentView)
            center.addObserver(self, selector: #selector(began), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            center.addObserver(self, selector: #selector(ended), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        }

        @objc private func began() { dragging = NSEvent.pressedMouseButtons != 0 }

        @objc private func resized() {
            resizing?.cancel()
            resizing = Task { if !Task.isCancelled { resizing = nil } }
        }

        @objc private func moved() {
            guard let scroll = enclosingScrollView, let rows = scroll.documentView else { return }
            let (old, now) = (last, scroll.contentView.bounds)
            last = now
            guard resizing == nil, now.size == old.size else { return }
            atEnd = rows.frame.height - now.maxY <= near
            if atEnd, !dragging, now.minY - old.minY > now.height { landed() }
        }

        /// Opened again during the drag, the thread would lose the bar the reader is holding.
        @objc private func ended() {
            if dragging, atEnd { landed() }
            dragging = false
        }
    }
}
#endif

/// The rows of a chat in a lazy stack, so a chat of thousands of items only builds what is in view. It follows the end while the reader is at the end,
/// and loads older items, keeping the row the reader was on, when they press Load earlier.
struct ChatThreadView: View {
    @Environment(ChatModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // NOTE: [13 Nov 2026] EK - Do not start at ScrollPosition(edge: .bottom) or scroll to the edge while the rows fit. SwiftUI then leaves the content offset by the thread's inset, 16pt in x and y on iOS 18.6.
    // `.contentMargins` in place of the padding moved the same shift to another chat (run 46929831372, issue 280).
    // See https://github.com/kulesy/ghostshell/issues/160
    @State private var position = ScrollPosition()
    @State private var overflows = false
    @State private var pinned = true
    @State private var away = false
    @State private var visible: [String] = []
    /// The items of the row the reader was on, so the row can be found again by what it draws even if its id changed.
    @State private var anchorKeys: [String] = []
    @State private var restoring: Task<Void, Never>?
    @State private var fade = FootFade()
    @State private var settlesAt = ContinuousClock.now
    @State private var containerHeight: CGFloat = 0
    @State private var landing: Task<Void, Never>?
    #if os(macOS)
    @State private var openings = 0
    #endif
    #if os(iOS)
    @State private var endCheck: Task<Void, Never>?
    @State private var endTries = 0
    #endif

    private static let near: CGFloat = 40
    private static let settle = Duration.milliseconds(500)
    #if os(iOS)
    private static let endID = "thread-end"
    #endif

    var body: some View {
        switch model.phase {
        case .loading:
            LoadState {
                ShellSpin(size: 1.5 * GhostMetrics.current.rem).foregroundStyle(Color.ghost.foreground)
                Text("Opening this chat")
            }
            .accessibilityElement(children: .combine)
        case .failed:
            LoadState {
                Text("Could not open this chat.")
                Button("Try again") { Task { await model.retry() } }.buttonStyle(.ghost(.outline))
            }
        case .loaded:
            thread
        }
    }

    // The page floats the button over the thread's bottom edge, centred, and fades it in once the reader is away from the end.
    private var thread: some View {
        scroller
            #if os(macOS)
            .id(openings)
            // The button's own fade would otherwise cross-fade the two threads, and the old one could stay up.
            .transition(.identity)
            #endif
            .overlay(alignment: .bottom) {
                if away {
                    Button("Scroll to end", systemImage: "arrow.down") {
                        pinned = true
                        #if os(macOS)
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) } completion: { Task { if pinned { reopen() } } }
                        #else
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
                        #endif
                    }
                    .labelStyle(.iconOnly).buttonStyle(.ghost(.floating, size: .icon))
                    // On the phone the icon button is 44 tall to touch, so the 16 gap is measured from the drawn square.
                    // The Mac's is the drawn square, and takes the page's 1rem, 15 on a pointer.
                    .padding(.bottom, macOr(GhostMetrics.current.rem, 16 - 6))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95)).combined(with: .offset(y: 16)))
                    .help("Scroll to end")
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: away)
    }

    private var scroller: some View {
        // A row wider than the screen once widened the content, and the scroll to the end then sat 16pt left (issue 280).
        // The width comes from the reader so no row can widen it, and a reader adds no ideal width that would widen the Mac pane.
        GeometryReader { geo in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.hasEarlier {
                        // The Mac's extra 1.5 a side makes up the page's 1pt border and wider text, for its 105 by 34.
                        Button { loadEarlier() } label: { Text("Load earlier").padding(.horizontal, macOr(1.5, 0)) }
                            .buttonStyle(.ghost(.outline, size: macOr(GhostButtonStyle.Size.regular, .compact)))
                            .disabled(model.loadingEarlier)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 16)
                            .threadRow()
                    }
                    let rows = model.rows
                    ForEach(Array(rows.enumerated()), id: \.element.id) { n, row in
                        ChatRowView(row: row, opened: model.opened, running: isRunning(row, last: n == rows.count - 1), fileLinks: model.chat.fileLinks,
                                    connectors: model.chat.session.connectors, gapAbove: n == 0 ? 0 : (Self.toolish(rows[n - 1]) && Self.toolish(row) ? 2 : ChatStyle.rowGap))
                            .equatable()
                            .threadRowIndex(n)
                            .threadRow()
                    }
                    BashLiveCards().threadRowIndex(rows.count).threadRow()
                    ForEach(HeldRules.rows(model.chat.status?.held ?? [])) { row in HeldRowView(row: row).padding(.top, ChatStyle.rowGap).threadRowIndex(rows.count + 1).threadRow() }
                    ForEach(model.chat.sending) { message in SendingBubble(message: message).padding(.top, ChatStyle.rowGap).threadRowIndex(rows.count + 2).threadRow() }
                    LiveArea().threadRowIndex(rows.count + 3).threadRow()
                        #if os(iOS)
                        .id(Self.endID)
                        #endif
                }
                .scrollTargetLayout()
                #if os(macOS)
                .background(EndJumps(near: Self.near) { if !pinned { Task { reopen() } } })
                #endif
                .frame(width: min(geo.size.width, ChatStyle.column + 2 * ChatStyle.threadInset))
                .padding(.vertical, ChatStyle.threadInset)
                .frame(width: geo.size.width)
                .threadContent()
                .chatText()
            }
            .threadSelecting(position: $position)
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollDismissesKeyboard(.never)
            #if os(iOS)
            // Picking part of a message ends when the reader scrolls or taps away from it.
            .onScrollPhaseChange { _, phase in if phase == .interacting { MessageSelection.of(model.chat).end() } }
            .simultaneousGesture(TapGesture().onEnded { MessageSelection.of(model.chat).end() })
            #endif
            .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.1) {
                visible = $0
                #if os(iOS)
                if !$0.isEmpty { endTries = 0 }
                #endif
            }
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(gap: geometry.contentSize.height - geometry.visibleRect.maxY, top: geometry.visibleRect.minY, content: geometry.contentSize.height, container: geometry.containerSize.height)
            } action: { old, new in
                overflows = new.content > new.container
                // NOTE: [1 Jan 2027] EK - Do not compare with old.container. On a Mac window shrink, no call has old and new heights that differ.
                // See https://github.com/kulesy/ghostshell/issues/570
                let heightChanged = new.container != containerHeight
                containerHeight = new.container
                let resized = new.content != old.content || heightChanged
                if heightChanged { settlesAt = .now + Self.settle }
                landing?.cancel()
                let settling = resized || .now < settlesAt
                let following = settling && pinned && overflows && new.gap > 0.5
                if settling {
                    // A jump made while already at the end re-measures the lazy rows, which can resize the content again and never settle.
                    // A resize also moves the offset on its own for a moment with the sizes unchanged, which is not the reader scrolling up.
                    if following { position.scrollTo(edge: .bottom) }
                    if !pinned, new.gap <= Self.near { landing = Task { await land() } }
                } else if new.gap <= Self.near {
                    pinned = true
                } else if new.top < old.top {
                    // Only a scroll up lets go of the end, as on the page. A box that grows under the thread leaves a gap too.
                    #if os(macOS)
                    // SwiftUI doesn't count a jump by the scroll bar as the reader's own scroll, so it would go back to the end once it measures the rows here.
                    // Placing the thread replaces that end, and marking it as the reader's a moment later stops it holding this spot too. Both at once does nothing.
                    // The iPhone needs none of it, and with it a tap on the status bar didn't reach the top.
                    if pinned, !position.isPositionedByUser {
                        position.scrollTo(y: new.top)
                        Task { if !pinned { position.isPositionedByUser = true } }
                    }
                    #endif
                    pinned = false
                }
                away = !pinned && new.gap > Self.near
                // A streamed line is about to be followed to the end, so it must not fade for the frame before the jump.
                let depth = following ? 0 : Self.fadeDepth(gap: new.gap, height: new.container)
                if fade.depth != depth { fade.depth = depth }
                #if os(iOS)
                endCheck?.cancel()
                endCheck = Task { await drawEnd() }
                #endif
            }
            .onChange(of: model.chat.scrollRequests) {
                pinned = true
                #if os(iOS)
                endTries = 0
                #endif
                if overflows { position.scrollTo(edge: .bottom) }
            }
            .onChange(of: model.earlierCount) { restore() }
            // NOTE: [19 Dec 2026] EK - An overlay that takes no taps. As a `.mask` here, the form card's field on the SE raised no keyboard (Swift run 50465329616).
            .overlay { FootFadeOverlay(fade: fade) }
            .accessibilityLabel("Messages")
            .background(Color.ghost.background.ignoresSafeArea())
        }
    }

    /// The page's `.transcript` fade: 12% of the thread's height, at most 2.5rem, built up with ease-in-out over the first 6rem away from the end.
    /// The page drops it while a suggested task's account menu is open, which a native menu needs no help with, as it draws above the thread.
    static func fadeDepth(gap: CGFloat, height: CGFloat) -> CGFloat {
        let rem = GhostMetrics.current.rem
        let t = min(1, max(0, gap) / (6 * rem))
        return (min(0.12 * height, 2.5 * rem) * t * t * (3 - 2 * t)).rounded()
    }

    /// A thread that comes to rest at its end while its sizes settle holds the end again, or the next resize would leave it short with the arrow on.
    private func land() async {
        try? await Task.sleep(for: Self.settle)
        guard !Task.isCancelled else { return }
        pinned = true
        away = false
    }

    #if os(macOS)
    /// A jump to the end crosses rows the lazy stack has only sized by a guess, so it can stop short or land on an empty screen.
    /// A thread always opens at its real end, so it opens there again. See https://github.com/kulesy/ghostshell/issues/587.
    private func reopen() {
        restoring?.cancel()
        landing?.cancel()
        position = ScrollPosition()
        pinned = true
        away = false
        settlesAt = .now + Self.settle
        openings += 1
    }
    #endif

    #if os(iOS)
    /// The lazy stack sizes unbuilt rows by estimate, so the end it scrolled to can have no row drawn. A scroll to the last element builds the real end.
    /// Tries are capped, as a row far taller than the screen also counts as none in view. See https://github.com/kulesy/ghostshell/issues/567.
    private func drawEnd() async {
        try? await Task.sleep(for: Self.settle)
        guard !Task.isCancelled, pinned, overflows, visible.isEmpty, endTries < 3 else { return }
        endTries += 1
        // The jump can move up from the estimate, which must not read as the reader scrolling up.
        settlesAt = .now + Self.settle
        position.scrollTo(id: Self.endID, anchor: .bottom)
    }
    #endif

    /// Puts the reader back on the row they were on. Rows not yet measured are sized by estimate, so one jump lands short and a few more settle it.
    private func restore() {
        guard let anchor = ChatRow.id(holding: anchorKeys, in: model.rows) else { return }
        restoring?.cancel()
        restoring = Task {
            // The list of rows in view follows the jump a moment later, so the first tries are not judged by it.
            for attempt in 0..<10 {
                position.scrollTo(id: anchor, anchor: .top)
                try? await Task.sleep(for: .milliseconds(120))
                let rows = model.rows
                guard !Task.isCancelled, let want = rows.firstIndex(where: { $0.id == anchor }),
                      let seen = rows.firstIndex(where: { visible.contains($0.id) }) else { return }
                if attempt >= 2, seen == want || seen == want - 1 { return }
            }
        }
    }

    private func loadEarlier() {
        guard !model.loadingEarlier else { return }
        // The row is picked once the page has arrived, because a jump to the top reports which rows are in view a moment after it lands.
        Task { await model.loadEarlier { anchorKeys = model.rows.first { visible.contains($0.id) }?.itemKeys ?? [] } }
    }

    /// The last group is the one still at work while a turn runs and no message waits to be sent.
    private func isRunning(_ row: ChatRow, last: Bool) -> Bool {
        guard last, case .group = row else { return false }
        return model.turn != .none && model.chat.sending.isEmpty
    }

    static func toolish(_ row: ChatRow) -> Bool {
        switch row {
        case .group: true
        case .item(let item):
            switch item.body {
            case .thinking: true
            case .tool(let call): ChatFold.drawsAsToolRow(call)
            default: false
            }
        }
    }
}

private extension View {
    /// Each row spans the thread and carries the inset itself. With the inset outside the rows, a scroll to the end could line a row's edge up with the screen's and leave the chat 16pt left (issue 280).
    func threadRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, ChatStyle.threadInset)
    }
}

private struct FootFadeOverlay: View {
    let fade: FootFade

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
            LinearGradient(colors: [Color.ghost.background.opacity(0), Color.ghost.background], startPoint: .top, endPoint: .bottom).frame(height: fade.depth)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
