import GhostShellKit
import SwiftUI

/// One session of the group: its state, when it last moved, what to do next about it and its roll-up. It opens to the whole reply and the sessions under it.
struct SubSessionCard: View {
    @Environment(AppModel.self) private var app
    @Environment(GroupCards.self) private var cards
    let node: SubLine
    let rows: [SessionRow]
    let now: Date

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
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { if let away { ChatLinks.openInBrowser(.web(away)) } else { app.navigator.openSession(row.id) } } label: {
                        Text(verbatim: name).font(.system(size: CardType.name, weight: .semibold)).multilineTextAlignment(.leading).lineLimit(3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name), \(pill.label)")
                    .accessibilityHint(away == nil ? "Opens the session" : "Opens claude.ai")
                    Spacer(minLength: 4)
                    Text(SidebarOutline.when(row.lastActivityAt, now: now)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Pill(pill: pill)
                if let step {
                    if step.source == .said {
                        Text(verbatim: step.text).font(CardType.line).lineLimit(3)
                    } else {
                        Text(verbatim: step.text).font(CardType.line.weight(.medium)).foregroundStyle(GroupTint.color(step.tone)).lineLimit(3)
                    }
                }
                if let main, step?.source != .pending { PullView(pull: main, row: row, said: step?.source == .pull) }
            }
            if !roll.isEmpty { Words(text: roll).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 4) {
                Spacer(minLength: 4)
                if let remote {
                    if let url = LinkedRules.page(remote.url) {
                        CardButton(title: "Open on claude.ai", icon: "arrow.up.right.square", label: "Open on claude.ai") { ChatLinks.openInBrowser(.web(url)) }
                    }
                } else {
                    CardButton(title: "Reply", icon: "bubble.left", label: "Reply to \(name)", pressed: cards.box(row.id).open) { if cards.box(row.id).open { dismissKeyboard() }; cards.flipBox(row.id) }
                }
                CardButton(title: "Archive", icon: "archivebox", label: "\(running || GroupRules.runningBelow(rows, row.id) > 0 ? "Stop and archive" : "Archive") \(name)") {
                    Task { await cards.archive(row, running: running, rows: rows) }
                }
                .disabled(cards.archiving.contains(row.id))
                if remote == nil || !node.subs.isEmpty {
                    CardButton(title: "Details", icon: open ? "chevron.down" : "chevron.right", label: "Details of \(name)", expanded: open) { cards.flip(row.id) }
                }
            }
            if open, remote == nil { DetailsView(row: row) }
            if cards.box(row.id).open, remote == nil { GroupReplyBox(row: row, name: name) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The page's card: the muted grey mixed 55% into the panel's background, with its border, at the page's xl radius.
        .background(Color.ghost.background.mix(with: Color.ghost.muted, by: 0.55), in: GhostShape(GhostRadius.xl))
        .overlay(GhostShape(GhostRadius.xl).strokeBorder(Color.ghost.border))
        .accessibilityElement(children: .contain)
        if open, !node.subs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(node.subs) { sub in SubSessionCard(node: sub, rows: rows, now: now) }
            }
            .padding(.leading, 16)
            .accessibilityLabel("Sub sessions of \(name)")
        }
    }
}

/// The page's card type, 15px for the name and 14px for the lines under it. The Mac keeps its own smaller scale.
enum CardType {
    #if os(iOS)
    static let name: CGFloat = 15
    static let line = Font.system(size: 14)
    #else
    static let name: CGFloat = 14
    static let line = Font.callout
    #endif
}

/// The page's `.sub-pill`: a bordered capsule, tinted by tone.
private struct Pill: View {
    let pill: StatePill

    var body: some View {
        Text(pill.label).font(.caption.weight(.medium)).foregroundStyle(GroupTint.color(pill.tone))
            .padding(.horizontal, 10).padding(.vertical, 1)
            .background(GroupTint.fill(pill.tone), in: Capsule())
            .overlay(Capsule().strokeBorder(border))
    }

    private var border: Color {
        switch pill.tone {
        case .needs: Color.ghost.warning.mix(with: Color.ghost.warningMuted, by: 0.45)
        case .ready: Color.green.opacity(0.4)
        case .error: Color.ghost.destructive.opacity(0.4)
        default: Color.ghost.border
        }
    }
}

/// A pull request's status and link. When the next-step line already said the status, only the link shows.
private struct PullView: View {
    let pull: PullStatus
    let row: SessionRow
    let said: Bool

    var body: some View {
        let line = GroupRules.pullLine(pull, row)
        VStack(alignment: .leading, spacing: 2) {
            if !said { Text(verbatim: line.text).font(CardType.line.weight(.medium)).foregroundStyle(GroupTint.color(line.tone)) }
            if let url = URL(string: pull.url) {
                Link(destination: url) { Text(verbatim: pull.url).font(.caption).underline().lineLimit(2).multilineTextAlignment(.leading) }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Pull request \(pull.number)")
            }
        }
    }
}

private struct CardButton: View {
    let title: String
    let icon: String
    let label: String
    var expanded: Bool?
    var pressed = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if expanded == nil { Image(systemName: icon) }
                Text(title)
                if expanded != nil { Image(systemName: icon).font(.system(size: 9, weight: .semibold)) }
            }
            .font(.caption)
            .padding(.horizontal, 6).padding(.vertical, 3)
            // The page's ghost button holds its accent fill while its box or details are open.
            .background(pressed || expanded == true ? Color.ghost.accent : .clear, in: GhostShape(GhostRadius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .phoneIconTouch()
        .foregroundStyle(.secondary)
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
        VStack(alignment: .leading, spacing: 6) {
            if let held {
                if (held.summary.reply ?? "").isEmpty {
                    Text("No reply yet.").font(.callout).foregroundStyle(.secondary)
                } else if let model {
                    // NOTE: [8 Nov 2026] EK - The markdown view reads a ChatModel from the environment for its code blocks. This one never runs, so it opens no stream and marks nothing read.
                    MarkdownView(blocks: ChatMarkdown.parse(held.summary.reply ?? ""), face: ChatStyle.smallFace)
                        .environment(\.markdownLeading, ChatStyle.smallFace.leading(in: ChatStyle.nestedLine))
                        .environment(model)
                        .selectableMarkdown()
                        // The container takes the label, because a label on selectable text loops on macOS 27. See https://github.com/kulesy/ghostshell/issues/133.
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Latest reply of \(row.title.isEmpty ? SidebarOutline.untitled : row.title)")
                }
            } else if let problem = cards.replyProblems[row.id] {
                Text("Could not load the reply: \(problem)").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Loading the reply").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 2)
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
}
