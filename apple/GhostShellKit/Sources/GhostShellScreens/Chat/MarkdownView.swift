import GhostShellKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Every size, colour and corner the thread is set in, the page's on both platforms.
enum ChatStyle {
    /// The iPhone's values were read at the page's 16pt `rem`, so a pointer's 15pt scales them.
    private static let k = GhostMetrics.current.scale

    // MARK: Text
    static let bodyFace = GhostFace.sans(14 * k)
    static let smallFace = GhostFace.sans(12 * k, relativeTo: .caption)
    /// A reply inside a card. Its inline code is the same size, so a line holding some is no taller than the rest.
    static let nestedFace = GhostFace.sans(13 * k, relativeTo: .caption)
    static let body = bodyFace.font
    static let small = smallFace.font
    static let captionFace = GhostFace.sans(11 * k, relativeTo: .caption2)
    static let caption = captionFace.font
    static let monoFace = GhostFace.mono(13 * k)
    static let mono = monoFace.font
    static let monoSmallFace = GhostFace.mono(12 * k, relativeTo: .caption)
    static let monoSmall = monoSmallFace.font
    static let labelWeight = Font.Weight.medium
    static let chipInk = AnyShapeStyle(Color.ghost.foreground)
    static let chipFont = Font.geist(12 * k, weight: .medium, relativeTo: .caption)
    static let optionDescription = body
    static let fieldFont = Font.geist(macOr(14, 16) * k)
    static func fieldPrompt(_ text: String) -> Text { Text(text).foregroundStyle(muted) }
    /// A no-break space either side of inline code stands in for padding, which an attributed string can't give. In mono it is 0.6em wide, and the kern
    /// takes it down to the page's 0.3rem.
    static let codePad = "\u{00A0}"
    static let codePadKern = -(0.6 * 13 - 0.3 * 16) * k
    static let summary = body
    static let toolSummary = monoSmall
    static let detailValue = monoSmall
    static let groupMeta = monoSmall
    static let thinkText = body
    static let codeAction = Font.geist(12 * k, weight: .medium, relativeTo: .caption)
    static let linkWeight = Font.Weight.medium

    // MARK: Line boxes
    /// The page's line heights. It sets replies tighter with a pointer.
    static let replyLine: CGFloat = macOr(1.4, 1.625) * 14 * k
    static let thinkLine: CGFloat = 1.625 * 14 * k
    static let codeLine = codeHeight(in: replyLine)
    /// A code line is never shorter than the line of the text around it, because a `pre` keeps its parent's strut.
    static func codeHeight(in line: CGFloat) -> CGFloat { max(1.6 * 13 * k, line) }
    static let noticeLine: CGFloat = 20 * k
    static let tableLine: CGFloat = 20 * k
    static let ioLine: CGFloat = 18 * k
    static let commandLine: CGFloat = 19.5 * k
    /// An agent's reply and a quote, 1.5 over 0.8125rem.
    static let nestedLine: CGFloat = 19.5 * k
    static let captionLine: CGFloat = 16 * k
    /// A divider line and the Working line keep the page's 1.5 from `body`, and a chapter heading sets its own 1.25rem.
    static let dividerLine: CGFloat = 1.5 * 12 * k
    static let workingLine: CGFloat = 1.5 * 14 * k
    static let chapterLine: CGFloat = 20 * k
    /// What each box adds to its font's own line: this much between two lines, and half of it above the first and under the last.
    static let lineSpacing = bodyFace.leading(in: replyLine)
    static let noticeLineSpacing = bodyFace.leading(in: noticeLine)
    static let tableLineSpacing = bodyFace.leading(in: tableLine)
    static let ioLineSpacing = monoSmallFace.leading(in: ioLine)
    static let commandLineSpacing = monoFace.leading(in: commandLine)
    static let noticeTracking: CGFloat = -0.35 * k
    /// The widest the thread's text runs, as on the page (46rem).
    static let column: CGFloat = 736 * k

    // MARK: Colours
    static let text = AnyShapeStyle(Color.ghost.foreground)
    static let muted = AnyShapeStyle(Color.ghost.mutedForeground)
    static let marker = AnyShapeStyle(Color.ghost.foreground)
    static let border = AnyShapeStyle(Color.ghost.border)
    static let card = AnyShapeStyle(Color.ghost.card)
    static let bubble = AnyShapeStyle(Color.ghost.secondary)
    static let codeBlock = AnyShapeStyle(Color.ghost.secondary)
    static let well = AnyShapeStyle(Color.ghost.secondary)
    static let inlineCode = Color.ghost.secondary
    static let chip = AnyShapeStyle(Color.ghost.secondary)
    static let link = Color.ghost.primary
    static let added = Color.ghost.successForeground
    static let removed = Color.ghost.destructive
    static let approvalEdge = AnyShapeStyle(Color.ghost.warning)
    static let fieldEdge = AnyShapeStyle(Color.ghost.input)
    static let warningText = AnyShapeStyle(Color.ghost.warningForeground)
    static let dock = AnyShapeStyle(Color.ghost.background)
    static let rail = AnyShapeStyle(Color.ghost.border)
    static let quoteBar = AnyShapeStyle(Color.ghost.border)
    static let selectedBorder = Color.ghost.primary
    /// The page tints a picked option 5% in light and 10% in dark.
    static func selectedFill(_ scheme: ColorScheme) -> Color { Color.ghost.primary.opacity(scheme == .dark ? 0.1 : 0.05) }
    static let optionFill = Color.clear
    static let optionEdge = Color.ghost.border

    // MARK: Corners
    /// The page's bubble: 0.25rem corners and a 0.875rem top right where corners are bevelled.
    static let bubbleShape = GhostCorner(topLeading: 0.25 * GhostMetrics.current.rem, topTrailing: (GhostMetrics.current.touch ? 0.25 : 0.875) * GhostMetrics.current.rem,
                                         bottomTrailing: 0.25 * GhostMetrics.current.rem, bottomLeading: 0.25 * GhostMetrics.current.rem)
    static let radiusCard = GhostMetrics.current.xl
    static let radiusNotice = GhostMetrics.current.lg
    static let radiusBlock = GhostMetrics.current.lg
    static let radiusQuoted = GhostMetrics.current.xl
    static let radiusInner = GhostMetrics.current.lg
    static let radiusSummary = GhostMetrics.current.md
    static let radiusButton = GhostMetrics.current.md

    // MARK: Layout
    static let threadInset: CGFloat = 16 * k
    static let bubbleFraction: CGFloat = 0.8
    /// The page's bubble has a transparent 1pt border, so its padding starts one point further in.
    static let bubblePadding = EdgeInsets(top: 9 * k, leading: 13 * k, bottom: 9 * k, trailing: 13 * k)
    static let listMarkerWidth: CGFloat = 16 * k
    /// WebKit draws a disc two thirds of the font's ascent, halved, so about 5pt at 14. Its centre sits about 5pt above the baseline.
    static let discSize: CGFloat = 5 * k
    static let discLift: CGFloat = 2.5 * k
    /// The page's margins between a reply's blocks, a thought's blocks, a list's items, and above a heading or either side of a rule.
    static let blockGap: CGFloat = macOr(16, 12) * k
    static let thinkGap: CGFloat = 8 * k
    static let itemGap: CGFloat = 4 * k
    static let headingGap: CGFloat = 20 * k
    /// `.items > li + li`, between two rows of the thread.
    static let rowGap: CGFloat = 20 * k
    /// `.live-think` and `.working`, which sit closer to the row above than a reply does.
    static let liveGap: CGFloat = 12 * k
    static let quoteGap: CGFloat = 16 * k
    static let tablePadding = EdgeInsets(top: 8 * k, leading: 8 * k, bottom: 8 * k, trailing: 8 * k)
    static let tableColumnGap: CGFloat = 16 * k
    static let tableHeadWeight = Font.Weight.medium
    static let tableRowHeight: CGFloat = 20 * k
    static let tableHeadHeight: CGFloat = 24 * k
    static let codeHead = EdgeInsets(top: 4 * k, leading: 16 * k, bottom: 0 * k, trailing: 8 * k)
    static let codeHeadHeight: CGFloat = 28 * k
    static let codeActionPadding: CGFloat = 8 * k
    static let codeBody = EdgeInsets(top: 4 * k, leading: 16 * k, bottom: 12 * k, trailing: 16 * k)
    static let summaryPadding = EdgeInsets(top: 4 * k, leading: 8 * k, bottom: 4 * k, trailing: 8 * k)
    static let summaryHeight: CGFloat = 20 * k
    static let groupHeight: CGFloat = 36 * k
    static let chevron = Font.system(size: 14 * k, weight: .semibold)
    static let chevronWidth: CGFloat = 14 * k
    static let groupIndent: CGFloat = 14 * k
    static let railPadding: CGFloat = 10 * k
    static let thinkIndent: CGFloat = 8 * k
    static let thinkBottom: CGFloat = 8 * k
    static let nestedIndent: CGFloat = 8 * k
    static let ioGap: CGFloat = 4 * k
    static let ioBottom: CGFloat = 8 * k
    static let ioPadding = EdgeInsets(top: 8 * k, leading: 12 * k, bottom: 8 * k, trailing: 12 * k)
    /// Includes the page's 1pt border, which this app draws inside the box.
    static let noticePadding = EdgeInsets(top: 13 * k, leading: 17 * k, bottom: 13 * k, trailing: 17 * k)
    static let noticeLamp: CGFloat = 4 * k
    static let cardPadding: CGFloat = 17 * k
    /// The height of an approval card around its body: padding both sides, the title, the two card gaps, the buttons' own top margin and one regular button (2.25rem, 44 on a phone).
    static let cardChrome: CGFloat = 2 * cardPadding + titleHeight + 2 * cardGap + actionsMargin + macOr(36, 44) * k
    /// The page's `max-height` for a card's field wells and diff (10rem, `.approval pre` wins over `.diff`) and for its All input (14rem). Each scrolls inside itself.
    static let wellHeight: CGFloat = 10 * GhostMetrics.current.rem
    static let openWellHeight: CGFloat = 14 * GhostMetrics.current.rem
    static let questionGap: CGFloat = 8 * k
    static let cardLamp: CGFloat = 4 * k
    static let titleAlignment = VerticalAlignment.top
    static let titleHeight: CGFloat = 20 * k
    static let diffInset: CGFloat = 8 * k
    static let diffRowPadding: CGFloat = 12 * k
    static let fieldHeight: CGFloat = macOr(36, 44)
    /// The page's 0.5rem between a card's parts, and the 1rem over its buttons less that gap.
    static let cardGap: CGFloat = 8 * k
    static let actionsMargin: CGFloat = 8 * k
    static let labelGap: CGFloat = 8 * k
    static let inputGap: CGFloat = 8 * k
    static let dockGap: CGFloat = 12 * k
    static let askMargin: CGFloat = 4 * k
    static let askGap: CGFloat = 12 * k
    /// The page's `.approval-path` and `.approval-note` margins, taken off the card's gap.
    static let pathMargin = EdgeInsets(top: -4 * k, leading: 20 * k, bottom: 0, trailing: 0)
    /// The page's 0.25rem between the lines of a suggested task.
    static let chipGap: CGFloat = 4 * k
    /// Includes the page's 1pt border and half of what its 16px line leaves over the text.
    static let chipPadding = EdgeInsets(top: 3.2 * k, leading: 9 * k, bottom: 3.2 * k, trailing: 9 * k)
    static let optionPadding = EdgeInsets(top: 11 * k, leading: 13 * k, bottom: 11 * k, trailing: 13 * k)
    static let questionFont = Font.geist(14 * k, weight: .semibold)
}

/// The page's lamp: a core in a dark socket with a thin ring, and a glow while something waits or works.
struct ChatLamp: View {
    let state: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View { ghostLamp.frame(width: 8, height: 8) }

    @ViewBuilder private var ghostLamp: some View {
        let lit = ["working", "active", "done", "waiting", "failed"].contains(state ?? "")
        if lit {
            let core = state == "waiting" ? Color.ghost.warning : state == "failed" ? Color.ghost.destructive : Color(white: 0.99)
            let socket = scheme == .dark ? Color(white: 0.0435) : Color.ghost.primary
            let glow = state == "waiting" ? Color.ghost.warning.opacity(0.45) : state == "working" ? (scheme == .dark ? Color(white: 0.99) : Color.ghost.success).opacity(0.45) : .clear
            Circle()
                .fill(RadialGradient(stops: [.init(color: core, location: 0), .init(color: core, location: 0.58), .init(color: socket, location: 0.64), .init(color: socket, location: 1)],
                                     center: .center, startRadius: 0, endRadius: 4))
                .overlay(Circle().inset(by: -0.5).stroke(Color.ghost.foreground.opacity(0.16), lineWidth: 1))
                .shadow(color: glow, radius: state == "waiting" ? 4.8 : 2.8)
        } else {
            Circle().inset(by: 0.5).stroke(Color.ghost.mutedForeground, lineWidth: 1)
        }
    }
}

extension View {
    /// The page's 1pt rule down the left of a group's rows and a thought's text.
    func railed(padding: CGFloat) -> some View {
        self.padding(.leading, padding).overlay(alignment: .leading) { Rectangle().fill(ChatStyle.rail).frame(width: 1).allowsHitTesting(false) }
    }

    /// The page's text colour.
    func chatText() -> some View { foregroundStyle(ChatStyle.text) }

    /// The page's line box on the Mac: `extra` is what its line height adds to the font's own, half above each line and half below. The phone keeps its own spacing.
    @ViewBuilder func pageLeading(_ extra: CGFloat) -> some View {
        #if os(macOS)
        lineSpacing(extra * GhostMetrics.current.scale).padding(.vertical, extra * GhostMetrics.current.scale / 2)
        #else
        self
        #endif
    }
}

/// Turns the Markdown tree's inline runs into one styled string. A link carries a URL that `ChatLink` reads when it is tapped.
enum MarkdownText {
    /// `room` gives the width a badge takes after the link at an address, or nil for a link with none. That much is left empty after the link and tagged
    /// with `BadgeGapKey`, for the badge to be drawn over.
    static func attributed(_ inlines: [MDInline], face: GhostFace = ChatStyle.bodyFace, room: ((String) -> CGFloat?)? = nil) -> AttributedString {
        var out = AttributedString()
        append(inlines, to: &out, style: Style(face: face, room: room))
        return out
    }

    private struct Style {
        var face: GhostFace
        var bold = false
        var italic = false
        var struck = false
        var link = false
        var room: ((String) -> CGFloat?)?
    }

    private static func append(_ inlines: [MDInline], to out: inout AttributedString, style: Style) {
        for inline in inlines {
            switch inline {
            case .text(let text):
                out += run(text, style)
            case .code(let text):
                var pad = run(ChatStyle.codePad, style)
                pad.kern = ChatStyle.codePadKern
                var code = pad + run(text, style) + pad
                code.font = style.bold ? ChatStyle.mono.bold() : ChatStyle.mono
                code.backgroundColor = ChatStyle.inlineCode
                out += code
            case .strong(let inner): var s = style; s.bold = true; append(inner, to: &out, style: s)
            case .em(let inner): var s = style; s.italic = true; append(inner, to: &out, style: s)
            case .del(let inner): var s = style; s.struck = true; append(inner, to: &out, style: s)
            case .link(let text, let url):
                var inner = AttributedString()
                var linked = style
                linked.link = true
                append(text, to: &inner, style: linked)
                inner.link = url
                Self.styleLink(&inner)
                out += inner
                if let room = style.room?(url.absoluteString) {
                    // The same no-break space as inline code's padding, so a line never parts the badge from the link, and the kern widens it to the badge.
                    let plain = Style(face: style.face)
                    var gap = run(ChatStyle.codePad, plain)
                    gap.kern = room - style.face.width(of: ChatStyle.codePad)
                    gap[BadgeGapKey.self] = url.absoluteString
                    out += gap
                }
            case .file(let text, let path, let line):
                var inner = AttributedString()
                var linked = style
                linked.link = true
                append(text, to: &inner, style: linked)
                inner.link = ChatLink.file(path: path, line: line).url
                Self.styleLink(&inner)
                out += inner
            case .image(let alt, _):
                out += run(alt, style)
            case .lineBreak:
                out += AttributedString("\n")
            }
        }
    }

    /// The app's tint is a neutral grey, so a link gets the page's link colour and an underline.
    private static func styleLink(_ text: inout AttributedString) {
        text.foregroundColor = ChatStyle.link
        text.underlineStyle = .single
    }

    private static func run(_ text: String, _ style: Style) -> AttributedString {
        var piece = AttributedString(text)
        let weight: Font.Weight = style.bold ? .bold : style.link ? ChatStyle.linkWeight : style.face.weight
        piece.font = style.italic ? style.face.oblique(weight: weight) : (style.bold ? style.face.font.bold() : style.link ? style.face.font.weight(weight) : style.face.font)
        if style.struck { piece.strikethroughStyle = .single }
        return piece
    }
}

private extension EnvironmentValues {
    @Entry var codeCanRun = false
}

extension EnvironmentValues {
    /// The space between a reply's lines, for a box whose text has its own line height.
    @Entry var markdownLeading = ChatStyle.lineSpacing
    @Entry var markdownCodeLine = ChatStyle.codeLine
}

extension View {
    /// Sets the Markdown inside on lines `height` tall in `face`.
    func markdownLine(_ face: GhostFace, _ height: CGFloat) -> some View {
        environment(\.markdownLeading, face.leading(in: height)).environment(\.markdownCodeLine, ChatStyle.codeHeight(in: height))
    }
}

/// A reply's Markdown blocks: headings, lists, quotes, code with a label and Copy, and tables. `canRun` lets a code block draw the Run slot, which
/// only a finished reply of the assistant does, as on the page. A streaming reply and a thinking block never do.
struct MarkdownView: View {
    @State private var refused: Set<String> = []
    let blocks: [MDBlock]
    var face: GhostFace = ChatStyle.bodyFace
    var canRun = false
    var gap = ChatStyle.blockGap
    /// A Claude message in the thread: its pull request and issue links get a badge, as the page's `.msg.claude` in the transcript.
    var linkBadges = false

    var body: some View {
        MarkdownBlocks(blocks: blocks, face: face, depth: 0, gap: gap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.codeCanRun, canRun)
            .environment(\.pictureGallery, MarkdownPieces.gallery(blocks, without: refused))
            .environment(\.refusedPictures, refused)
            .environment(\.refusePicture) { refused.insert($0) }
            .environment(\.linkBadges, linkBadges)
            .modifier(LinkWatch(urls: linkBadges ? MarkdownPieces.linkURLs(blocks) : []))
    }
}

/// A reply's or a quote's blocks, one under another at the page's margins.
private struct MarkdownBlocks: View {
    let blocks: [MDBlock]
    let face: GhostFace
    let depth: Int
    let gap: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { n, block in
                MarkdownBlockView(block: block, face: face, depth: depth, gap: gap)
                    .padding(.top, n == 0 ? 0 : space(above: block, after: blocks[n - 1]))
            }
        }
    }

    private func space(above block: MDBlock, after previous: MDBlock) -> CGFloat {
        switch (previous, block) {
        case (.rule, _), (_, .rule), (_, .heading): ChatStyle.headingGap
        default: gap
        }
    }
}

/// Keeps the status of a message's links current while it is on screen, from a task that starts over when the links change, so a reply still being
/// written holds still before its links are asked about.
private struct LinkWatch: ViewModifier {
    @Environment(AppModel.self) private var app: AppModel?
    @State private var message = UUID()
    let urls: [String]

    private struct Job: Equatable {
        var urls: [String]
        var on: Bool
    }

    /// Asked about only while the app is in front, and again each time it comes back, as the page does on `visibilitychange`.
    private var on: Bool { app?.index?.features?.linkStatus == true && app?.visible == true }

    func body(content: Content) -> some View {
        content.task(id: Job(urls: urls, on: on)) {
            guard let app else { return }
            await app.links.watch(urls, client: app.client, on: on)
        }
        .onAppear { app?.links.draw(urls, for: message) }
        .onChange(of: urls) { app?.links.draw(urls, for: message) }
        .onDisappear { app?.links.draw([], for: message) }
    }
}

private struct MarkdownBlockView: View {
    let block: MDBlock
    let face: GhostFace
    let depth: Int
    let gap: CGFloat
    @Environment(\.markdownLeading) private var leading

    var body: some View {
        switch block {
        case .paragraph(let inlines):
            InlineRuns(inlines: inlines, face: face, lineSpacing: leading, kind: .paragraph)
        case .heading(let level, let inlines):
            let (face, line) = Self.heading(level)
            InlineRuns(inlines: inlines, face: face, lineSpacing: face.leading(in: line))
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .code(let lang, let text):
            CodeBlockView(block: ChatCodeBlock(language: lang, text: text))
        case .rule:
            Hairline()
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: ChatStyle.itemGap) {
                ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(ordered ? "\(start + n)." : nil, depth: depth)
                        VStack(alignment: .leading, spacing: ChatStyle.itemGap) {
                            InlineRuns(inlines: item.text, face: face, lineSpacing: leading)
                            ForEach(Array(item.children.enumerated()), id: \.offset) { _, child in
                                MarkdownBlockView(block: child, face: face, depth: depth + 1, gap: gap)
                            }
                        }
                    }
                }
            }
        case .quote(let inner):
            HStack(alignment: .top, spacing: ChatStyle.quoteGap) {
                RoundedRectangle(cornerRadius: 1).fill(ChatStyle.quoteBar).frame(width: 2)
                MarkdownBlocks(blocks: inner, face: face, depth: depth, gap: gap)
                    .foregroundStyle(ChatStyle.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .table(let head, let rows):
            TableView(head: head, rows: rows, face: face)
        }
    }

    /// The page's heading sizes and their line boxes.
    private static func heading(_ level: Int) -> (GhostFace, CGFloat) {
        let (size, line): (CGFloat, CGFloat) = switch level { case 1: (20, 28); case 2: (18, 28); case 3: (16, 24); default: (14, 21) }
        let k = GhostMetrics.current.scale
        return (GhostFace.sans(size * k, relativeTo: .headline), line * k)
    }

    /// The page's `list-style: disc`, and `circle` one level in, each a drawn shape because the bullet glyph is smaller than the page's.
    @ViewBuilder private func marker(_ number: String?, depth: Int) -> some View {
        Group {
            if let number {
                Text(number).font(face.font).monospacedDigit().foregroundStyle(ChatStyle.marker)
            } else if depth == 0 {
                Circle().fill(ChatStyle.marker).frame(width: ChatStyle.discSize, height: ChatStyle.discSize)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + ChatStyle.discLift }
            } else {
                Circle().strokeBorder(ChatStyle.marker, lineWidth: 1).frame(width: ChatStyle.discSize, height: ChatStyle.discSize)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + ChatStyle.discLift }
            }
        }
        .frame(minWidth: ChatStyle.listMarkerWidth, alignment: .trailing)
    }
}

private struct TableView: View {
    let head: [[MDInline]]
    let rows: [[[MDInline]]]
    let face: GhostFace

    var body: some View {
        // A table wider than the thread scrolls sideways, as on the page. Left to size itself it widens the whole thread past the screen.
        ViewThatFits(in: .horizontal) {
            grid.frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.horizontal) { grid }
        }
        .overlay(GhostCorner(ChatStyle.radiusInner).strokeBorder(ChatStyle.border))
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: ChatStyle.tableColumnGap, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(head.enumerated()), id: \.offset) { _, cell in cellText(cell).fontWeight(ChatStyle.tableHeadWeight).frame(minHeight: ChatStyle.tableHeadHeight, alignment: .leading) }
            }
            .padding(.vertical, ChatStyle.tablePadding.top)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Hairline().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in cellText(cell).frame(minHeight: ChatStyle.tableRowHeight, alignment: .leading) }
                }
                .padding(.vertical, ChatStyle.tablePadding.top)
            }
        }
        .padding(.horizontal, ChatStyle.tablePadding.leading)
    }

    private func cellText(_ cell: [MDInline]) -> some View {
        InlineRuns(inlines: cell, face: face, lineSpacing: ChatStyle.tableLineSpacing, kind: .cell).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A rule one point thick in the page's border colour.
struct Hairline: View {
    var body: some View { Rectangle().fill(ChatStyle.border).frame(height: 1) }
}

/// A fenced block: its language, Copy, and the feature slot for Run, above the code, which scrolls sideways rather than wrapping. A block with a Run
/// button wraps instead, with its command lines marked, so the owner sees all of what Run would run.
struct CodeBlockView: View {
    @Environment(ChatModel.self) private var model
    @Environment(\.codeCanRun) private var canRun
    @Environment(\.markdownCodeLine) private var line
    let block: ChatCodeBlock
    @Environment(\.chatToast) private var toast
    @State private var copied = false

    private func copy() {
        ChatLinks.copy(block.text)
        if let toast { toast(ChatToast(text: "Copied to clipboard")); return }
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    private var leading: CGFloat { ChatStyle.monoFace.leading(in: line) }

    private var wraps: Bool {
        canRun && model.chat.terminalAvailable && TerminalRules.runnableBlock(language: block.language, text: block.text) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if !block.language.isEmpty { Text(block.language).font(ChatStyle.monoSmall).foregroundStyle(ChatStyle.muted) }
                Spacer(minLength: 0)
                // The page's Copy and Run are both ghost buttons in the text colour, Copy first.
                HStack(spacing: 4) {
                    Button(copied ? "Copied" : "Copy") { copy() }
                        .buttonStyle(.borderless).font(ChatStyle.codeAction).foregroundStyle(ChatStyle.text)
                        .padding(.horizontal, ChatStyle.codeActionPadding)
                        .accessibilityLabel("Copy code")
                    if canRun { ChatSlots.runButton(block, model.chat) }
                }
            }
            .frame(minHeight: ChatStyle.codeHeadHeight)
            .padding(ChatStyle.codeHead)
            if wraps {
                Self.marked(block).font(ChatStyle.mono).lineSpacing(leading).fixedSize(horizontal: false, vertical: true)
                    .threadLeaf(verbatim: block.text, spacing: leading, native: true)
                    .commandMarks().padding(.vertical, leading / 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ChatStyle.codeBody)
            } else {
                ScrollView(.horizontal) {
                    Text(block.text).font(ChatStyle.mono).lineSpacing(leading).fixedSize(horizontal: true, vertical: true)
                        .threadLeaf(verbatim: block.text, spacing: leading, native: true).padding(.vertical, leading / 2)
                        .padding(ChatStyle.codeBody)
                }
                .scrollIndicators(.automatic)
                .threadClipped()
            }
        }
        .background(ChatStyle.codeBlock, in: GhostCorner(ChatStyle.radiusBlock))
    }

    /// The block's text with each command, and the lines a backslash joins to it, tagged so the marks can be drawn behind them. The text is the block's, character for character.
    private static func marked(_ block: ChatCodeBlock) -> Text {
        let lines = block.text.components(separatedBy: "\n")
        let ranges = TerminalRules.commandLines(language: block.language, text: block.text)
            .filter { $0.upperBound < lines.count }.sorted { $0.lowerBound < $1.lowerBound }
        var out: Text?
        func add(_ piece: Text) { out = out.map { $0 + piece } ?? piece }
        var next = 0
        for range in ranges where range.lowerBound >= next {
            if range.lowerBound > next { add(Text(lines[next..<range.lowerBound].joined(separator: "\n") + "\n")) }
            add(Text(lines[range].joined(separator: "\n")).customAttribute(CommandMark()))
            next = range.upperBound + 1
            if next < lines.count { add(Text("\n")) }
        }
        if next < lines.count { add(Text(lines[next...].joined(separator: "\n"))) }
        return out ?? Text(block.text)
    }
}

/// Tags a command in the laid out code, which an attributed string cannot do for a rounded fill.
struct CommandMark: TextAttribute {}

extension View {
    /// Fills a rounded rectangle behind each line of a tagged command, as the page's `.cmd` does with `box-decoration-break: clone`.
    func commandMarks() -> some View {
        backgroundPreferenceValue(Text.LayoutKey.self) { found in
            GeometryReader { geo in
                if let item = found.first {
                    let origin = geo[item.origin]
                    ForEach(Array(CommandMarkRects.lines(item.layout).enumerated()), id: \.offset) { _, rect in
                        GhostCorner(GhostMetrics.current.sm).fill(Color.ghost.foreground.opacity(0.12))
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: origin.x + rect.minX, y: origin.y + rect.minY)
                    }
                }
            }
        }
    }
}

private enum CommandMarkRects {
    static func lines(_ layout: Text.Layout) -> [CGRect] {
        var out: [CGRect] = []
        for line in layout {
            for run in line where run[CommandMark.self] != nil {
                let rect = run.typographicBounds.rect
                if rect.width > 0 { out.append(rect) }
            }
        }
        return out
    }
}

extension View {
    /// Gives each link in `text` an accessibility action that opens it through the app's link handler. A link's own accessibility press hands its URL to the
    /// system instead, so without these a person using VoiceOver, or a script driving the app, could not open a file link.
    func linkActions(_ text: AttributedString) -> some View { modifier(LinkActions(text: text)) }

    /// Lets the markdown's text be selected, except on iOS 27, where selectable text spends a tap on itself and every link took two taps.
    /// A chat message there is copied from its menu. See https://github.com/kulesy/ghostshell/issues/148.
    @ViewBuilder func selectableMarkdown() -> some View {
        #if os(iOS)
        if #available(iOS 27, *) { self } else { textSelection(.enabled) }
        #else
        selectable()
        #endif
    }

    /// The system's text selection, left off in a Mac chat, where the thread's own selection covers the text.
    @ViewBuilder func selectable() -> some View {
        #if os(macOS)
        modifier(SelectableMarkdown())
        #else
        textSelection(.enabled)
        #endif
    }
}

#if os(macOS)
/// In a chat the thread's own selection reaches every block, so the system's, which stops at the block, stays off.
private struct SelectableMarkdown: ViewModifier {
    @Environment(\.threadSelection) private var selection

    @ViewBuilder func body(content: Content) -> some View {
        if selection == nil { content.textSelection(.enabled) } else { content }
    }
}
#endif

private struct LinkActions: ViewModifier {
    @Environment(\.openURL) private var openURL
    let text: AttributedString

    func body(content: Content) -> some View {
        let links = text.runs.compactMap { run in run.link.map { (url: $0, name: String(text[run.range].characters)) } }
        content.accessibilityActions {
            ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                Button("Open \(link.name)") { openURL(link.url) }
            }
        }
    }
}
