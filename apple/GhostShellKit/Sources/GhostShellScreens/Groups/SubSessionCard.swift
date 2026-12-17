import GhostShellKit
import SwiftUI

/// One session of the group: its state, when it last moved, what to do next about it and its roll-up. It opens to the whole reply and the sessions under it.
struct SubSessionCard: View {
    @Environment(AppModel.self) private var app
    @Environment(GroupCards.self) private var cards
    let node: SubLine
    let rows: [SessionRow]
    let now: Date
    let drawn: [SessionRow]
    let focus: FocusState<LandingSpot?>.Binding
    @State private var titleHover = false

    var body: some View {
        let row = node.row
        let open = cards.opened.contains(row.id)
        let name = row.title.isEmpty ? SidebarOutline.untitled : row.title
        let heard = cards.said[row.id]?.summary
        let main = GroupRules.mainPull(cards.pulls[row.id]?.pulls)
        let step = GroupRules.nextStep(row, heard: heard, pull: main)
        let pill = GroupRules.pill(row)
        let roll = GroupRules.rollup(rows, of: row.id, now: now)
        let running = GroupRules.isRunning(row)
        // A session on another computer is replied to on claude.ai. Its title opens there too, unless it has a card open, as its row in the list does.
        let remote = row.remote
        let away = LinkedRules.browser(row)
        let acts = HStack(spacing: CardType.actsGap) {
            if let remote {
                if let url = LinkedRules.page(remote.url) {
                    CardButton(title: "Open on claude.ai", icon: .external, label: "Open on claude.ai") { ChatLinks.openInBrowser(.web(url)) }
                }
            } else {
                CardButton(title: "Reply", icon: .reply, label: "Reply to \(name)", pressed: cards.box(row.id).open) { if cards.box(row.id).open { dismissKeyboard() }; cards.flipBox(row.id) }
            }
            CardButton(title: "Archive", icon: .archive, label: "\(running || GroupRules.runningBelow(rows, row.id) > 0 ? "Stop and archive" : "Archive") \(name)") {
                Task { await cards.archive(row, running: running, rows: rows, near: GroupRules.landing(after: row.id, drawn: drawn, rows: rows)) }
            }
            .disabled(cards.archiving.contains(row.id))
            if remote == nil || !node.subs.isEmpty {
                CardButton(title: "Details", icon: .details(open: open), label: "Details of \(name)", expanded: open) { cards.flip(row.id) }
            }
        }
        VStack(alignment: .leading, spacing: CardType.family) {
            VStack(alignment: .leading, spacing: CardType.gap) {
                VStack(alignment: .leading, spacing: CardType.inner) {
                    HStack(alignment: .firstTextBaseline, spacing: CardType.headGap) {
                        Button { if let away { ChatLinks.openInBrowser(.web(away)) } else { app.navigator.openSession(row.id) } } label: {
                            Text(verbatim: name).font(CardType.title).cardLine(0.9375, 1.375).underline(titleHover).multilineTextAlignment(.leading).lineLimit(CardType.titleLines)
                        }
                        .buttonStyle(.plain)
                        #if os(macOS)
                        // Focusable without keyboard navigation turned on, so an archive can land here. That focus is outside the button, so Return is handled here too.
                        .focusable()
                        .onKeyPress(.return, phases: .down) { _ in
                            app.navigator.openSession(row.id)
                            return .handled
                        }
                        .focused(focus, equals: .card(row.id))
                        .focusEffectDisabled()
                        .focusRing(focus.wrappedValue == .card(row.id))
                        #endif
                        .onHover { titleHover = $0 }
                        .accessibilityLabel("\(name), \(pill.label)")
                        .accessibilityHint(away == nil ? "Opens the session" : "Opens claude.ai")
                        Spacer(minLength: 4)
                        Text(SidebarOutline.when(row.lastActivityAt, now: now)).font(CardType.small.monospacedDigit()).foregroundStyle(CardType.muted)
                    }
                    Pill(pill: pill)
                    if let step {
                        if step.source == .said {
                            Text(verbatim: step.text).font(CardType.line).cardLine(0.875, 1.375).lineLimit(3)
                        } else {
                            Text(verbatim: step.text).font(CardType.lineMedium).foregroundStyle(GroupTint.color(step.tone)).cardLine(0.875, 1.375).lineLimit(3)
                        }
                    }
                    if let main, step?.source != .pending { PullView(pull: main, row: row, said: step?.source == .pull) }
                }
                #if os(macOS)
                // The page's `margin-top: auto` on the foot: a card stretched to its row's height keeps the buttons at the bottom.
                .frame(maxHeight: .infinity, alignment: .top)
                #endif
                #if os(macOS)
                // The page's `.sub-foot`: the roll-up and the buttons share a line, and wrap onto two when they do not fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0.5 * CardType.rem) {
                        if !roll.isEmpty { Words(text: roll).font(CardType.small).foregroundStyle(CardType.muted).cardLine(0.75, 1).fixedSize(horizontal: true, vertical: false) }
                        Spacer(minLength: 0)
                        acts
                    }
                    VStack(alignment: .leading, spacing: 0.25 * CardType.rem) {
                        Words(text: roll).font(CardType.small).foregroundStyle(CardType.muted).cardLine(0.75, 1)
                        acts.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                #else
                if !roll.isEmpty { Words(text: roll).font(CardType.small).foregroundStyle(CardType.muted) }
                HStack(spacing: 4) {
                    Spacer(minLength: 4)
                    acts
                }
                #endif
                if open, remote == nil { DetailsView(row: row) }
                if cards.box(row.id).open, remote == nil { GroupReplyBox(row: row, name: name) }
            }
            .padding(CardType.pad)
            .frame(maxWidth: .infinity, maxHeight: CardType.stretch, alignment: .topLeading)
            // The page's card: the muted grey mixed 55% into the panel's background, with its border, at the page's xl radius.
            .background(Color.ghost.background.mix(with: Color.ghost.muted, by: 0.55), in: CardType.round(GhostMetrics.current.xl))
            .overlay(CardType.round(GhostMetrics.current.xl).strokeBorder(Color.ghost.border))
            .accessibilityElement(children: .contain)
            if open, !node.subs.isEmpty {
                CardList(nodes: node.subs, rows: rows, now: now, drawn: drawn, focus: focus)
                #if os(macOS)
                // The page's `.sub-under`: indented by 0.75rem, then a 1px rule, then 0.75rem more.
                .padding(.leading, 0.75 * CardType.rem)
                .overlay(alignment: .leading) { Rectangle().fill(Color.ghost.border).frame(width: 1) }
                .padding(.leading, 0.75 * CardType.rem)
                #else
                .padding(.leading, 16)
                #endif
                .accessibilityLabel("Sub sessions of \(name)")
            }
        }
        #if os(macOS)
        .foregroundStyle(Color.ghost.foreground)
        #endif
    }
}

/// The cards of one list. The page lays them in a grid of 18rem columns, an open card or one with its reply box open on a row of its own. A phone stacks them.
struct CardList: View {
    @Environment(GroupCards.self) private var cards
    let nodes: [SubLine]
    let rows: [SessionRow]
    let now: Date
    let drawn: [SessionRow]
    let focus: FocusState<LandingSpot?>.Binding

    var body: some View {
        #if os(macOS)
        CardGrid(minimum: 18 * CardType.rem, gap: CardType.family) {
            ForEach(nodes) { node in
                SubSessionCard(node: node, rows: rows, now: now, drawn: drawn, focus: focus)
                    .layoutValue(key: WholeRow.self, value: cards.opened.contains(node.row.id) || cards.box(node.row.id).open)
            }
        }
        #else
        VStack(alignment: .leading, spacing: CardType.family) {
            ForEach(nodes) { SubSessionCard(node: $0, rows: rows, now: now, drawn: drawn, focus: focus) }
        }
        #endif
    }
}

#if os(macOS)
private struct WholeRow: LayoutValueKey { static let defaultValue = false }

/// The page's `.sub-lines` grid. Cards in a row share its height, and the rules for the columns and the rows are `CardGridRules`.
private struct CardGrid: Layout {
    let minimum: CGFloat
    let gap: CGFloat

    private func plan(_ width: CGFloat, _ subviews: Subviews) -> (columns: Int, cells: [CardGridRules.Cell]) {
        let columns = CardGridRules.columns(width: width, minimum: minimum, gap: gap)
        return (columns, CardGridRules.cells(full: subviews.map { $0[WholeRow.self] }, columns: columns))
    }

    /// Each row's height is its tallest card's, measured at the width the card gets.
    private func heights(_ width: CGFloat, _ subviews: Subviews) -> (columns: Int, cells: [CardGridRules.Cell], rows: [CGFloat]) {
        let (columns, cells) = plan(width, subviews)
        let column = CardGridRules.columnWidth(width: width, columns: columns, gap: gap)
        var rows = [CGFloat](repeating: 0, count: (cells.last?.row ?? -1) + 1)
        for (subview, cell) in zip(subviews, cells) {
            let wide = column * CGFloat(cell.span) + gap * CGFloat(cell.span - 1)
            rows[cell.row] = max(rows[cell.row], subview.sizeThatFits(ProposedViewSize(width: wide, height: nil)).height)
        }
        return (columns, cells, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimum
        let found = heights(width, subviews)
        return CGSize(width: width, height: found.rows.reduce(0, +) + gap * CGFloat(max(0, found.rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let found = heights(bounds.width, subviews)
        let column = CardGridRules.columnWidth(width: bounds.width, columns: found.columns, gap: gap)
        var tops: [CGFloat] = []
        var top = bounds.minY
        for height in found.rows { tops.append(top); top += height + gap }
        for (subview, cell) in zip(subviews, found.cells) {
            let wide = column * CGFloat(cell.span) + gap * CGFloat(cell.span - 1)
            // A card with a row to itself has nothing to stretch to, and a set height would take room from its text for its boxes.
            let height = subview[WholeRow.self] ? nil : found.rows[cell.row]
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(cell.column) * (column + gap), y: tops[cell.row]), anchor: .topLeading, proposal: ProposedViewSize(width: wide, height: height))
        }
    }
}
#endif

/// The page's card type. On a phone that is 15pt for the name and 14pt for the lines under it, as the page's `rem` of 16pt gives. A pointer's `rem` is 15pt, so the Mac takes the same `rem` multiples.
enum CardType {
    static let rem = GhostMetrics.current.rem
    #if os(iOS)
    static let title = Font.system(size: 15, weight: .semibold)
    static let line = Font.system(size: 14)
    static let lineMedium = Font.system(size: 14).weight(.medium)
    static let small = Font.caption
    static let pillFont = Font.caption.weight(.medium)
    static let pad: CGFloat = 12
    static let gap: CGFloat = 10
    static let inner: CGFloat = 6
    static let family: CGFloat = 8
    static let headGap: CGFloat = 8
    static let actsGap: CGFloat = 4
    static let titleLines: Int? = 3
    static let linkLines: Int? = 2
    static let stretch: CGFloat? = nil
    static let pullGap: CGFloat = 2
    static let muted = AnyShapeStyle(HierarchicalShapeStyle.secondary)
    #else
    static let title = Font.geist(0.9375 * rem, weight: .semibold)
    static let line = Font.geist(0.875 * rem)
    static let lineMedium = Font.geist(0.875 * rem, weight: .medium)
    static let small = Font.geist(0.75 * rem)
    static let pillFont = Font.geist(0.75 * rem, weight: .medium)
    static let pad = rem
    static let gap = 0.5 * rem
    static let inner = 0.5 * rem
    static let family = 0.75 * rem
    static let headGap = 0.75 * rem
    static let actsGap = 0.25 * rem
    static let titleLines: Int? = nil
    static let linkLines: Int? = nil
    static let stretch: CGFloat? = .infinity
    static let pullGap = 0.125 * rem
    static let muted = AnyShapeStyle(Color.ghost.mutedForeground)
    #endif
}

extension CardType {
    /// The page rounds the card and its reply box, which `ghost.css` leaves out of its bevel list, so the Mac draws them round. A phone keeps its own shape.
    static func round(_ radius: CGFloat) -> some InsettableShape {
        #if os(macOS)
        RoundedRectangle(cornerRadius: radius)
        #else
        GhostShape(radius)
        #endif
    }
}

extension View {
    /// The page's `:focus-visible` ring: 2px outside a rounded box, in the ring colour. The Mac only, where the system's own ring is switched off.
    func focusRing(_ shown: Bool, radius: CGFloat = GhostMetrics.current.sm) -> some View {
        overlay { if shown { RoundedRectangle(cornerRadius: radius + 2).strokeBorder(Color.ghost.ring, lineWidth: 2).padding(-2) } }
    }
}

/// The page's `.sub-pill`: a bordered capsule, tinted by tone.
private struct Pill: View {
    let pill: StatePill

    var body: some View {
        Text(pill.label).font(CardType.pillFont).foregroundStyle(GroupTint.color(pill.tone)).cardLine(0.75, 1.125)
            // The page's padding sits inside its 1px border, so the Mac adds the border to it.
            .padding(.horizontal, 0.625 * CardType.rem + macOr(1, 0)).padding(.vertical, 0.0625 * CardType.rem + macOr(1, 0))
            .background(GroupTint.fill(pill.tone), in: Capsule())
            .overlay(Capsule().strokeBorder(border))
    }

    private var border: Color {
        #if os(macOS)
        GroupTint.border(pill.tone)
        #else
        switch pill.tone {
        case .needs: Color.ghost.warning.mix(with: Color.ghost.warningMuted, by: 0.45)
        case .ready: Color.green.opacity(0.4)
        case .error: Color.ghost.destructive.opacity(0.4)
        default: Color.ghost.border
        }
        #endif
    }
}

/// A pull request's status and link. When the next-step line already said the status, only the link shows.
private struct PullView: View {
    let pull: PullStatus
    let row: SessionRow
    let said: Bool
    @State private var hover = false
    @FocusState private var focused: Bool

    var body: some View {
        let line = GroupRules.pullLine(pull, row)
        VStack(alignment: .leading, spacing: CardType.pullGap) {
            if !said { Text(verbatim: line.text).font(CardType.lineMedium).foregroundStyle(GroupTint.color(line.tone)).cardLine(0.875, 1.375) }
            if let url = URL(string: pull.url) {
                Link(destination: url) { Text(verbatim: pull.url).font(CardType.small).cardLine(0.75, 1).underline().lineLimit(CardType.linkLines).multilineTextAlignment(.leading) }
                    .foregroundStyle(hover ? AnyShapeStyle(Color.ghost.foreground) : CardType.muted)
                    .onHover { hover = $0 }
                    #if os(macOS)
                    .focused($focused)
                    .focusEffectDisabled()
                    .focusRing(focused)
                    #endif
                    .accessibilityLabel("Pull request \(pull.number)")
            }
        }
    }
}

/// The icons of a card's buttons. The page draws its own Lucide paths for them, and a phone keeps the system's symbols.
private enum CardIcon {
    case reply, archive, external, details(open: Bool)

    var symbol: String {
        switch self {
        case .reply: "bubble.left"
        case .archive: "archivebox"
        case .external: "arrow.up.right.square"
        case .details(let open): open ? "chevron.down" : "chevron.right"
        }
    }

    var shape: PageIconShape {
        switch self {
        case .reply: .messageSquare
        case .archive: .archive
        case .external: .externalLink
        case .details: .chevronRight
        }
    }
}

private struct CardButton: View {
    let title: String
    let icon: CardIcon
    let label: String
    var expanded: Bool?
    var pressed = false
    let action: () -> Void
    @State private var hover = false
    @FocusState private var focused: Bool

    // The page's ghost button reads in the muted colour, and in the accent's text colour when it is held open or hovered.
    private var ink: AnyShapeStyle {
        #if os(macOS)
        pressed || expanded == true || hover ? AnyShapeStyle(Color.ghost.accentForeground) : CardType.muted
        #else
        CardType.muted
        #endif
    }

    var body: some View {
        Button(action: action) {
            #if os(macOS)
            // The page's xs ghost button: 1.5rem high, a 0.75rem icon before the word, and Details' 0.875rem chevron after it, turned down when open.
            HStack(spacing: 0.25 * CardType.rem) {
                if expanded == nil { PageIcon(icon.shape, size: 0.75 * CardType.rem) }
                Text(title)
                if expanded != nil { PageIcon(icon.shape, size: 0.875 * CardType.rem).rotationEffect(.degrees(expanded == true ? 90 : 0)) }
            }
            .font(.geist(0.75 * CardType.rem, weight: .medium))
            .padding(.horizontal, 0.375 * CardType.rem).frame(height: 1.5 * CardType.rem)
            // The page's ghost button holds its accent fill while its box or details are open, and half of it on hover.
            .background(pressed || expanded == true ? Color.ghost.accent : hover ? Color.ghost.accent.opacity(0.5) : .clear, in: GhostShape(GhostRadius.md))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            #else
            HStack(spacing: 3) {
                if expanded == nil { Image(systemName: icon.symbol) }
                Text(title)
                if expanded != nil { Image(systemName: icon.symbol).font(.system(size: 9, weight: .semibold)) }
            }
            .font(.caption)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(pressed || expanded == true ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .focused($focused)
        .focusEffectDisabled()
        // The page's `.btn:focus-visible`: a ring-coloured border and a 3px ring at half strength.
        .overlay {
            if focused {
                GhostShape(GhostRadius.md).strokeBorder(Color.ghost.ring)
                GhostShape(GhostRadius.md).strokeBorder(Color.ghost.ring.opacity(0.5), lineWidth: 3).padding(-3)
            }
        }
        #endif
        .phoneIconTouch()
        .foregroundStyle(ink)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(expanded.map { $0 ? "expanded" : "collapsed" } ?? "")
    }
}

/// The whole of the session's latest reply, read when the card opens and again when the session moves.
private struct DetailsView: View {
    @Environment(GroupCards.self) private var cards
    @Environment(AppModel.self) private var app
    let row: SessionRow
    @State private var model: ChatModel?

    var body: some View {
        let stamp = GroupRules.stamp(row)
        let held = cards.replies[row.id]
        VStack(alignment: .leading, spacing: Self.gap) {
            if let held {
                if (held.summary.reply ?? "").isEmpty {
                    note("No reply yet.")
                } else if let model {
                    reply(model, held.summary.reply ?? "")
                }
            } else if let problem = cards.replyProblems[row.id] {
                note("Could not load the reply: \(problem)")
            } else {
                note("Loading the reply")
            }
        }
        #if os(iOS)
        .padding(.top, 2)
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if model == nil, let client = app.client {
                let chat = ChatContext(sessionID: row.id, client: client)
                chat.toasts = app.toasts
                model = ChatModel(chat: chat)
            }
        }
        .task(id: stamp) { await cards.readReply(row) }
    }

    #if os(macOS)
    private static let gap: CGFloat = 0
    private static let face = GhostFace.sans(0.8125 * CardType.rem)
    private func note(_ text: String) -> some View {
        // The page's `.status-note`.
        Text(text).font(.geist(0.8125 * CardType.rem)).foregroundStyle(CardType.muted).cardLine(0.8125, 1.25).padding(0.5 * CardType.rem)
    }
    #else
    private static let gap: CGFloat = 6
    private static let face = ChatStyle.smallFace
    private func note(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(CardType.muted) }
    #endif

    @ViewBuilder private func reply(_ model: ChatModel, _ text: String) -> some View {
        // NOTE: [8 Nov 2026] EK - The markdown view reads a ChatModel from the environment for its code blocks. This one never runs, so it opens no stream and marks nothing read.
        let markdown = MarkdownView(blocks: ChatMarkdown.parse(text), face: Self.face)
            .environment(model)
            .selectableMarkdown()
            // The container takes the label, because a label on selectable text loops on macOS 27. See https://github.com/kulesy/ghostshell/issues/133.
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Latest reply of \(row.title.isEmpty ? SidebarOutline.untitled : row.title)")
        #if os(macOS)
        // The page's `.sub-reply`: a bordered box on the page's background, 18rem at most, that scrolls.
        let shape = CardType.round(GhostMetrics.current.md)
        HuggingScroll(maxHeight: 18 * CardType.rem) {
            // The page's 1.5 line height over Geist's own 1.3.
            markdown.environment(\.markdownLeading, 0.2 * 0.8125 * CardType.rem).padding(.horizontal, 0.75 * CardType.rem).padding(.vertical, 0.5 * CardType.rem)
        }
        .background(Color.ghost.background, in: shape)
        .overlay(shape.strokeBorder(Color.ghost.border))
        #else
        markdown
        #endif
    }
}
