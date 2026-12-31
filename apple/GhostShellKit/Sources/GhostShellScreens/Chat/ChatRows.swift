import GhostShellKit
import SwiftUI

/// One row of the thread. It is `Equatable`, so a row draws again only when its own item, its open state or what it depends on changes.
struct ChatRowView: View, Equatable {
    @Environment(ChatModel.self) private var model
    let row: ChatRow
    let opened: Set<String>
    let running: Bool
    let fileLinks: Bool
    let connectors: [String: String]
    let gapAbove: CGFloat

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.row == b.row && a.running == b.running && a.fileLinks == b.fileLinks && a.connectors == b.connectors && a.opened == b.opened && a.gapAbove == b.gapAbove
    }

    var body: some View {
        Group {
            switch row {
            case .group(let group):
                ToolGroupView(group: group, opened: opened, running: running, connectors: connectors)
            case .item(let item):
                ItemView(item: item, opened: opened, connectors: connectors)
            }
        }
        .padding(.top, gapAbove)
    }
}

private struct ItemView: View {
    @Environment(ChatModel.self) private var model
    let item: ChatItem
    let opened: Set<String>
    let connectors: [String: String]

    var body: some View {
        switch item.body {
        case .user(let message): UserMessageView(item: item, message: message, opened: opened)
        case .assistant(_, let text): AssistantMessageView(item: item, text: text)
        case .thinking(_, let text): ThinkRow(key: item.key, text: text, open: opened.contains(item.key))
        case .tool(let call): ToolItemView(item: item, call: call, opened: opened, connectors: connectors)
        case .result, .other: EmptyView()
        case .system(let notice): SystemNoticeView(key: item.key, notice: notice, open: opened.contains(item.key))
        case .bash(let run): BashItemView(item: item, bash: run)
        case .divider(let text): DividerLine(text: text)
        case .model(let name): DividerLine(text: "Model set to \(ChatText.modelLabel(name))")
        case .routine(let name): DividerLine(text: "Started by the \(name) routine")
        case .scheduled(let name): DividerLine(text: "Started by the \(name) scheduled session")
        }
    }
}

// MARK: Messages

/// The time under a message. It reads `today`, so a new day words it again.
struct MessageTime: View {
    @Environment(ChatModel.self) private var model
    let at: Date?
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        if let at {
            let _ = model.today
            Text(ChatTime.sentAt(at))
                .font(ChatStyle.caption).monospacedDigit().foregroundStyle(ChatStyle.muted).cssLine(ChatStyle.captionFace, ChatStyle.captionLine)
                .accessibilityLabel("Sent \(ChatTime.sentAt(at))")
        }
    }
}

struct UserMessageView: View {
    @Environment(ChatModel.self) private var model
    let item: ChatItem
    let message: UserMessage
    let opened: Set<String>

    var body: some View {
        let (quotes, text) = ChatText.splitQuotes(message.text)
        let body = ChatText.lf(text)
        VStack(alignment: .trailing, spacing: 8) {
            if !message.files.isEmpty || !message.images.isEmpty {
                ChatSlots.attachments(ChatAttachments(files: message.files, images: message.images, source: .user), model.chat)
            }
            ForEach(Array(quotes.enumerated()), id: \.offset) { n, quote in
                QuotedView(quote: quote, open: opened.contains("\(item.key)q\(n)"), key: "\(item.key)q\(n)")
            }
            if !body.isEmpty {
                BubbleWidth() {
                    bubbleText(body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ChatStyle.bubblePadding)
                        .background(ChatStyle.bubble, in: ChatStyle.bubbleShape)
                }
                .frame(maxWidth: ChatStyle.column * 0.8, alignment: .trailing)
            }
            // The page pulls the time a quarter rem into the gap under the bubble.
            MessageTime(at: item.at).padding(.top, -4)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contextMenu { Button("Copy") { ChatLinks.copy(message.text) }; ChatSlots.messageActions(item, model.chat) }
    }

    /// The bubble's words. On iPhone "Select text" swaps them for a view that can be selected from.
    @ViewBuilder private func bubbleText(_ body: String) -> some View {
        #if os(iOS)
        let selection = MessageSelection.of(model.chat)
        if selection.key == item.key {
            SelectableMessage(text: SelectableText.plain(body), selection: selection)
        } else {
            plainText(body)
        }
        #else
        plainText(body)
        #endif
    }

    private func plainText(_ body: String) -> some View {
        Text(verbatim: body)
            .font(ChatStyle.body).lineSpacing(ChatStyle.lineSpacing)
            .threadLeaf(verbatim: body, spacing: ChatStyle.lineSpacing)
            .padding(.vertical, ChatStyle.lineSpacing / 2)
            .selectableMarkdown()
    }
}

/// Holds a bubble to a share of the width it is offered, which the page sets at 80%.
/// A bubble that wraps fills its whole share, as the page's fit-content does.
private struct BubbleWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[0].sizeThatFits(fitted(proposal, subviews[0]))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fit = fitted(proposal, subviews[0])
        let size = subviews[0].sizeThatFits(fit)
        subviews[0].place(at: CGPoint(x: bounds.maxX - size.width, y: bounds.minY), proposal: ProposedViewSize(size))
    }

    private func fitted(_ proposal: ProposedViewSize, _ bubble: LayoutSubview) -> ProposedViewSize {
        guard let width = proposal.width else { return proposal }
        let ideal = bubble.sizeThatFits(.unspecified).width
        return ProposedViewSize(width: min(ideal, width * ChatStyle.bubbleFraction), height: proposal.height)
    }
}

/// A message a waiting restart is keeping, drawn as one still sending with a note on when it goes.
struct HeldRowView: View {
    @Environment(ChatModel.self) private var model
    let row: HeldRow

    var body: some View {
        switch row {
        case .bubble(let key, let message, let note):
            SendingBubble(message: SendingMessage(text: message.text, files: message.files), key: key, note: note)
        case .item(let item):
            ChatRowView(row: .item(item), opened: model.opened, running: false, fileLinks: model.chat.fileLinks, connectors: model.chat.session.connectors, gapAbove: 0)
        case .note(_, let text):
            DividerLine(text: text, lines: nil)
        }
    }
}

/// A message the composer has sent and the transcript does not hold yet.
struct SendingBubble: View {
    let message: SendingMessage
    /// Names a held message's quotes, whose `SendingMessage` is made again on each draw.
    var key: String?
    var note: String?
    @Environment(ChatModel.self) private var model

    var body: some View {
        let (quotes, text) = ChatText.splitQuotes(message.text)
        let body = ChatText.lf(text)
        VStack(alignment: .trailing, spacing: 8) {
            if !message.files.isEmpty || !message.images.isEmpty {
                let refs = message.images.indices.map { ChatImageRef(ref: message.ref($0), type: message.images[$0].mediaType) }
                ChatSlots.attachments(ChatAttachments(files: message.files, images: refs, source: .user, sending: message.images.map(\.data)), model.chat)
            }
            ForEach(Array(quotes.enumerated()), id: \.offset) { n, quote in
                let id = "\(key ?? "sending\(message.id)")q\(n)"
                QuotedView(quote: quote, open: model.opened.contains(id), key: id)
            }
            if !body.isEmpty {
                BubbleWidth() {
                    Text(verbatim: body)
                        .font(ChatStyle.body).cssLine(ChatStyle.bodyFace, ChatStyle.replyLine)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ChatStyle.bubblePadding)
                        .background(ChatStyle.bubble, in: ChatStyle.bubbleShape)
                }
                .frame(maxWidth: ChatStyle.column * 0.8, alignment: .trailing)
            }
            if let note {
                Text(verbatim: note).font(ChatStyle.caption).foregroundStyle(ChatStyle.muted).multilineTextAlignment(.trailing).cssLine(ChatStyle.captionFace, ChatStyle.captionLine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .opacity(0.6)
        // A label on the stack alone would replace the message's own text for VoiceOver.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sending")
    }
}

private struct QuotedView: View {
    let quote: ChatText.Quote
    let open: Bool
    let key: String
    @Environment(ChatModel.self) private var model

    var body: some View {
        Button { model.toggle(key) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "quote.opening").font(ChatStyle.caption).foregroundStyle(ChatStyle.muted).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    if let from = quote.from {
                        Text("From \(from.isEmpty ? "another session" : from)").font(ChatStyle.caption).fontWeight(.medium).foregroundStyle(ChatStyle.muted)
                            .cssLine(ChatStyle.captionFace, ChatStyle.noticeLine)
                    }
                    Text(verbatim: ChatText.lf(quote.text)).font(ChatStyle.small).foregroundStyle(ChatStyle.muted).lineLimit(open ? nil : 3).multilineTextAlignment(.leading)
                        .cssLine(ChatStyle.smallFace, ChatStyle.nestedLine)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .overlay(GhostCorner(ChatStyle.radiusQuoted).strokeBorder(ChatStyle.border))
            .frame(maxWidth: ChatStyle.column * 0.8, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(open ? "Shows less" : "Shows all of the quote")
    }
}

struct AssistantMessageView: View {
    @Environment(ChatModel.self) private var model
    let item: ChatItem
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            reply
            MessageTime(at: item.at)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu { Button("Copy") { ChatLinks.copy(text) }; ChatSlots.messageActions(item, model.chat) }
    }

    @ViewBuilder private var reply: some View {
        let blocks = model.blocks(key: item.key, text: text)
        #if os(iOS)
        let selection = MessageSelection.of(model.chat)
        if selection.key == item.key {
            SelectableMessage(text: SelectableText.make(blocks), selection: selection)
        } else {
            MarkdownView(blocks: blocks, canRun: true, linkBadges: true).selectableMarkdown()
        }
        #else
        MarkdownView(blocks: blocks, canRun: true, linkBadges: true).selectableMarkdown()
        #endif
    }
}

// MARK: Thinking and tools

/// A disclosure line, as the page's tool and group summaries: a chevron, the lead, and the trailing facts.
private struct DisclosureLine<Lead: View, Trail: View>: View {
    let open: Bool
    var chevron = true
    var font = ChatStyle.summary
    var minHeight: CGFloat = 0
    let toggle: () -> Void
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if chevron { Image(systemName: "chevron.right").font(ChatStyle.chevron).rotationEffect(.degrees(open ? 90 : 0)).frame(width: ChatStyle.chevronWidth) }
                lead
                trail
            }
            .font(font)
            .foregroundStyle(open || hovering ? ChatStyle.text : ChatStyle.muted)
            .frame(minHeight: ChatStyle.summaryHeight)
            .padding(ChatStyle.summaryPadding)
            .frame(minHeight: minHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Color.secondary.opacity(0.1) : .clear, in: GhostCorner(ChatStyle.radiusSummary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityValue(open ? "expanded" : "collapsed")
    }
}

/// A Thought in the thread, and the live one while it is being written, which stays open until it ends.
struct ThinkRow: View {
    @Environment(ChatModel.self) private var model
    let key: String
    var name = "Thought"
    let text: String
    let open: Bool
    var toggles = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DisclosureLine(open: open, chevron: false, toggle: { if toggles { model.toggle(key) } }) {
                Text(name).fontWeight(.medium)
            } trail: {
                Text(verbatim: ChatText.preview(text)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            }
            if open {
                // The page's `.think-text` spaces its blocks closer than a reply's.
                MarkdownView(blocks: model.blocks(key: key, text: text), face: ChatStyle.bodyFace, gap: ChatStyle.thinkGap)
                    .markdownLine(ChatStyle.bodyFace, ChatStyle.thinkLine)
                    .foregroundStyle(ChatStyle.muted).selectable()
                    .railed(padding: 12)
                    .padding(.leading, ChatStyle.thinkIndent).padding(.trailing, 8).padding(.bottom, ChatStyle.thinkBottom)
            }
        }
    }
}

/// A tool's input or output in a scrolling box.
struct ToolIO: View {
    let text: String
    var maxHeight: CGFloat = 220
    /// The approval cards set a command a size larger than the thread does.
    var command = false

    var body: some View {
        ScrollView(.vertical) {
            let spacing = command ? ChatStyle.commandLineSpacing : ChatStyle.ioLineSpacing
            Text(verbatim: text).font(command ? ChatStyle.mono : ChatStyle.monoSmall).lineSpacing(spacing)
                .threadLeaf(verbatim: text, spacing: spacing, native: true)
                .padding(.vertical, spacing / 2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(ChatStyle.ioPadding)
        }
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .threadClipped()
        .background(ChatStyle.well, in: GhostCorner(ChatStyle.radiusInner))
    }
}

private func statusColor(_ status: ToolStatus) -> AnyShapeStyle {
    switch status {
    case .failed, .denied: AnyShapeStyle(ChatStyle.removed)
    case .ok: AnyShapeStyle(ChatStyle.added)
    default: ChatStyle.muted
    }
}

struct ToolRowView: View {
    @Environment(ChatModel.self) private var model
    let call: ToolCall
    let open: Bool
    let connectors: [String: String]

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.ioGap) {
            DisclosureLine(open: open, chevron: false, toggle: { model.toggle(call.id) }) {
                HStack(spacing: 4) {
                    let server = ChatText.serverLabel(call.name, connectors: connectors)
                    if !server.isEmpty { Text(server).foregroundStyle(ChatStyle.muted) }
                    Text(ChatText.toolLabel(call.name)).fontWeight(.medium)
                }
                .layoutPriority(1)
            } trail: {
                HStack(spacing: 8) {
                    Text(verbatim: call.summary).font(ChatStyle.toolSummary).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    Text(call.status.word).font(ChatStyle.small).foregroundStyle(statusColor(call.status))
                }
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ToolIO(text: ChatText.clip(Self.inputText(call), lines: 500, characters: 50_000))
                    if let output = call.output, !output.isEmpty { ToolIO(text: ChatText.clip(output, lines: 500, characters: 50_000)) }
                }
                .padding(.leading, ChatStyle.nestedIndent).padding(.trailing, 8).padding(.bottom, ChatStyle.ioBottom)
            }
            if !call.images.isEmpty {
                ChatSlots.attachments(ChatAttachments(files: [], images: call.images, source: .toolResult(tool: call.name)), model.chat)
                    .padding(.leading, ChatStyle.nestedIndent)
            }
        }
    }

    static func inputText(_ call: ToolCall) -> String {
        if call.name == "Bash" { return ChatText.lf(call.input["command"]?.string ?? "") }
        if case .null = call.input { return "{}" }
        return call.input.pretty()
    }
}

/// A tool call that stands alone, such as a question, a chip, a chapter heading, a widget or a form.
private struct ToolItemView: View {
    @Environment(ChatModel.self) private var model
    let item: ChatItem
    let call: ToolCall
    let opened: Set<String>
    let connectors: [String: String]

    var body: some View {
        if call.name.hasSuffix("__spawn_task") {
            ChipCard(call: call)
        } else if call.name.hasSuffix("__mark_chapter") {
            HStack(spacing: 12) {
                Text(call.input["title"]?.string ?? "Chapter").font(ChatStyle.body).fontWeight(.semibold)
                Rectangle().fill(ChatStyle.border).frame(height: 1)
            }
            .cssLine(ChatStyle.bodyFace, ChatStyle.chapterLine)
            .accessibilityAddTraits(.isHeader)
        } else if ChatFold.isWidget(call) {
            ChatSlots.widget(call, model.chat)
        } else if ChatFold.isForm(call) {
            FormItemView(call: call, chat: model.chat) { ToolRowView(call: call, open: opened.contains(call.id), connectors: connectors) }
        } else if call.name.hasSuffix("__dismiss_task") {
            EmptyView()
        } else {
            ToolRowView(call: call, open: opened.contains(call.id), connectors: connectors)
        }
    }
}

/// A task Claude suggested, as the page draws it. The folder it starts in, Start and Dismiss come from `ChatSlots.chipActions`.
private struct ChipCard: View {
    @Environment(ChatModel.self) private var model
    let call: ToolCall
    @State private var dismissed = false

    var body: some View {
        let input = call.input
        VStack(alignment: .leading, spacing: ChatStyle.chipGap) {
            Text(verbatim: GroupRules.chipKind(tool: call.name)).font(ChatStyle.small).fontWeight(.medium).foregroundStyle(ChatStyle.muted)
            Text(verbatim: input["title"]?.string ?? "Untitled task").font(ChatStyle.body).fontWeight(.semibold).cssLine(ChatStyle.bodyFace, 21 * GhostMetrics.current.scale)
            if let tldr = input["tldr"]?.string, !tldr.isEmpty { Text(verbatim: tldr).font(ChatStyle.body).foregroundStyle(ChatStyle.muted).noticeLine() }
            if let prompt = input["prompt"]?.string, !prompt.isEmpty { ToolIO(text: ChatText.clip(prompt, lines: 8), maxHeight: macOr(144 * GhostMetrics.current.scale, 144)).padding(.top, ChatStyle.chipGap) }
            ChatSlots.chipActions(call, model.chat)
        }
        .padding(ChatStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { GhostCorner(ChatStyle.radiusCard).fill(ChatStyle.card).shadow(color: .black.opacity(macOr(0.1, 0)), radius: 1.5, y: 1) }
        .overlay(GhostCorner(ChatStyle.radiusCard).strokeBorder(ChatStyle.border))
        .onPreferenceChange(ChipDismissed.self) { [$dismissed] now in $dismissed.wrappedValue = now }
        .opacity(macOr(dismissed ? 0.6 : 1, 1))
    }
}

struct ToolGroupView: View {
    @Environment(ChatModel.self) private var model
    let group: ChatGroup
    let opened: Set<String>
    let running: Bool
    let connectors: [String: String]

    var body: some View {
        let open = opened.contains(group.id)
        let summary = group.summary
        VStack(alignment: .leading, spacing: 2) {
            DisclosureLine(open: open, minHeight: ChatStyle.groupHeight, toggle: { model.toggle(group.id) }) {
                HStack(spacing: 6) {
                    if running { Spinner(size: .mini) }
                    Text(running ? ChatFold.step(group.rows, connectors: connectors) : summary.title)
                        .fontWeight(.medium).lineLimit(running ? 1 : nil).truncationMode(.tail).fixedSize(horizontal: false, vertical: true).noticeLine()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } trail: {
                HStack(spacing: 8) {
                    if summary.edited {
                        Text("+\(summary.added)").foregroundStyle(ChatStyle.added)
                        Text("-\(summary.removed)").foregroundStyle(ChatStyle.removed)
                    }
                    if running, let began = ChatFold.start(of: group.rows) {
                        EverySecond { now in
                            Text(ChatText.duration(ms: Int(now.timeIntervalSince(began) * 1000)))
                        }
                    } else {
                        Text(summary.note).foregroundStyle(summary.status == .failed ? AnyShapeStyle(ChatStyle.removed) : ChatStyle.muted)
                    }
                }
                .font(ChatStyle.groupMeta)
                .monospacedDigit()
                .fixedSize(horizontal: true, vertical: false)
            }
            if open {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(group.rows) { item in
                        switch item.body {
                        case .thinking(_, let text): ThinkRow(key: item.key, text: text, open: opened.contains(item.key))
                        case .tool(let call): ToolRowView(call: call, open: opened.contains(call.id), connectors: connectors)
                        default: EmptyView()
                        }
                    }
                }
                .railed(padding: ChatStyle.railPadding)
                .padding(.leading, ChatStyle.groupIndent)
            } else {
                let shots = group.rows.flatMap { item -> [(image: ChatImageRef, tool: String)] in if case .tool(let c) = item.body { c.images.map { (image: $0, tool: c.name) } } else { [] } }
                if !shots.isEmpty {
                    ChatSlots.attachments(ChatAttachments(files: [], images: shots.map(\.image), source: .toolResult(tool: ""), imageTools: shots.map(\.tool)), model.chat).padding(.leading, macOr(1.1 * GhostMetrics.current.rem, 25.6))  // The page's 1.6rem inset, less the 0.5rem its group hangs outside the chat column on a Mac.
                }
            }
        }
    }
}

// MARK: Notices, commands and dividers

private struct SystemNoticeView: View {
    @Environment(ChatModel.self) private var model
    let key: String
    let notice: SystemNotice
    let open: Bool

    var body: some View {
        let failed = notice.state == "failed"
        HStack(alignment: .top, spacing: 12) {
            ChatLamp(state: notice.state).padding(.top, ChatStyle.noticeLamp)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: notice.title).font(ChatStyle.body).fontWeight(.medium).tracking(ChatStyle.noticeTracking).noticeLine()
                    .foregroundStyle(failed ? AnyShapeStyle(ChatStyle.removed) : ChatStyle.text)
                if let text = notice.text, !text.isEmpty {
                    Text(verbatim: ChatText.lf(text)).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing)
                        .foregroundStyle(failed ? AnyShapeStyle(ChatStyle.removed.opacity(0.9)) : ChatStyle.muted)
                        .threadLeaf(verbatim: ChatText.lf(text), spacing: ChatStyle.noticeLineSpacing, native: true)
                        .padding(.vertical, ChatStyle.noticeLineSpacing / 2)
                }
                if let output = notice.output, !output.isEmpty { ToolIO(text: ChatText.clip(output, lines: 500, characters: 50_000), maxHeight: 144) }
                if !notice.details.isEmpty {
                    DisclosureLine(open: open, font: ChatStyle.small, toggle: { model.toggle(key) }) {
                        Text("Details")
                    } trail: { EmptyView() }
                    .padding(.leading, -8)
                    if open {
                        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                            ForEach(Array(notice.details.enumerated()), id: \.offset) { _, detail in
                                GridRow {
                                    Text(verbatim: detail.label).foregroundStyle(ChatStyle.muted).cssLine(ChatStyle.smallFace, ChatStyle.noticeLine)
                                    let gap = ChatStyle.monoSmallFace.leading(in: ChatStyle.noticeLine)
                                    Text(verbatim: ChatText.lf(detail.value)).font(ChatStyle.detailValue).lineSpacing(gap)
                                        .threadLeaf(verbatim: ChatText.lf(detail.value), spacing: gap, native: true).padding(.vertical, gap / 2)
                                }
                            }
                        }
                        .font(ChatStyle.small)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(ChatStyle.noticePadding)
        .background(ChatStyle.card, in: GhostCorner(ChatStyle.radiusNotice))
        .overlay(GhostCorner(ChatStyle.radiusNotice).strokeBorder(ChatStyle.border))
    }
}

private struct DividerLine: View {
    let text: String
    var lines: Int? = 2

    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(ChatStyle.border).frame(height: 1)
            Text(verbatim: text).font(ChatStyle.small).fontWeight(.medium).foregroundStyle(ChatStyle.muted).lineLimit(lines).multilineTextAlignment(.center).layoutPriority(1)
            Rectangle().fill(ChatStyle.border).frame(height: 1)
        }
        .cssLine(ChatStyle.smallFace, ChatStyle.dividerLine)
    }
}
