import GhostShellKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Where the page puts the focus after an archive: a card's title, or the summary line when no card is left.
enum LandingSpot: Hashable {
    case card(String), summary
}

/// The Sub sessions panel: a summary line, then the group's sessions as cards in the parts Waiting on you, Working, Recent activity and Idle.
/// A chat that is not a group's lists the sessions nested under it the same way, and has no `target`.
struct SubSessionsPanel: View {
    @Environment(AppModel.self) private var app
    let target: GroupTarget?
    let chat: String
    let cards: GroupCards
    @State private var now = Date()
    @FocusState private var focus: LandingSpot?

    var body: some View {
        if let index = app.index {
            let all = index.rows
            let scope = GroupRules.scope(index, chat: chat)
            let needs = cards.needs(in: scope)
            let rows = needs.isEmpty ? all : all.map { GroupRules.withPulls($0, needs) }
            let lines = target.map { GroupRules.lines(index, $0, now: now, needs: needs) } ?? GroupRules.lines(index, chat: chat, now: now, needs: needs)
            let parts = GroupRules.parts(lines, now: now)
            let drawn = GroupBucket.shown.flatMap { GroupRules.drawn(parts[$0] ?? [], open: cards.opened) }
            let summary = GroupRules.summaryLine(index, chat: chat, now: now, needs: needs)
            let key = drawn.map { "\($0.id)\(GroupRules.stamp($0))" }.joined(separator: ",") + "|" + scope.map { "\($0.id)\(GroupRules.stamp($0))" }.joined(separator: ",")
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: PanelType.spacing) {
                        if !summary.isEmpty {
                            Words(text: summary).font(PanelType.summary).foregroundStyle(Color.ghost.foreground).cardLine(0.8125, 1.25).padding(PanelType.summaryPad)
                                #if os(macOS)
                                .focusable().focused($focus, equals: .summary)
                                #endif
                        }
                        #if os(macOS)
                        // The page's `.status-part + .status-part`: 1.25rem between the parts.
                        VStack(alignment: .leading, spacing: 1.25 * CardType.rem) { partViews(parts, rows, drawn) }
                        #else
                        partViews(parts, rows, drawn)
                        #endif
                        if lines.isEmpty, let target { Text(GroupRules.emptyNote(target)).font(PanelType.note).foregroundStyle(CardType.muted).cardLine(0.8125, 1.25).padding(PanelType.notePad) }
                        if cards.failed { Text("Could not read what these sessions last said.").font(PanelType.note).foregroundStyle(CardType.muted).cardLine(0.8125, 1.25).padding(PanelType.notePad) }
                    }
                    .padding(PanelType.pad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                #if os(iOS)
                .modifier(ReplyButtonsInView(cards: cards, proxy: proxy))
                #endif
                }
                if let toast = cards.toast { ToastBar(toast: toast, dismiss: { cards.toast = nil }) }
            }
            .environment(cards)
            #if os(macOS)
            // After an archive the page moves the focus to the first of the card's children, the next card and the previous card still on show, else the summary line.
            .onChange(of: cards.landing) { land(drawn) }
            .onChange(of: drawn.map(\.id)) { land(drawn) }
            #endif
            .background(Color.ghost.background, ignoresSafeAreaEdges: [])
            .clipped()
            // Looks when the cards change and every 20 seconds, because pull request answers go stale after a minute. A hidden app does not ask.
            .task(id: "\(key)|\(app.visible)") {
                while true {
                    if app.visible { await cards.refresh(index, chat: chat, drawn: drawn) }
                    guard await pause(20) else { return }
                    now = Date()
                }
            }
            .confirmationDialog(cards.stopQuestion.map { "Stop and archive \u{201C}\($0.title)\u{201D}?" } ?? "", isPresented: stopping, presenting: cards.stopQuestion) { question in
                Button("Stop and archive", role: .destructive) { Task { await cards.confirmStop(question) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.detail) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sub sessions")
        }
    }

    @ViewBuilder private func partViews(_ parts: [GroupBucket: [SubLine]], _ rows: [SessionRow], _ drawn: [SessionRow]) -> some View {
        ForEach(GroupBucket.shown, id: \.self) { bucket in
            if let part = parts[bucket], !part.isEmpty { PartView(bucket: bucket, lines: part, rows: rows, now: now, drawn: drawn, focus: $focus) }
        }
    }

    #if os(macOS)
    private func land(_ drawn: [SessionRow]) {
        guard let landing = cards.landing, !drawn.contains(where: { $0.id == landing.id }) else { return }
        cards.landing = nil
        // The page moves the focus before it asks the server. This runs after the answer, so it leaves a box someone has started typing in alone.
        if NSApp.keyWindow?.firstResponder is NSText { return }
        let shown = Set(drawn.map(\.id))
        focus = landing.near.first(where: shown.contains).map { .card($0) } ?? .summary
    }
    #endif

    private var stopping: Binding<Bool> {
        Binding(get: { cards.stopQuestion != nil }, set: { if !$0 { cards.stopQuestion = nil } })
    }
}

#if os(iOS)
/// Scrolls the focused reply box's Send above the keyboard, which covers it otherwise. The row also moves when the keyboard comes up and when "Not sent" appears above it.
private struct ReplyButtonsInView: ViewModifier {
    let cards: GroupCards
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        let problem = cards.focusing.map { cards.box($0).problem } ?? ""
        content
            .onChange(of: cards.focusing) { reveal() }
            .onChange(of: problem) { reveal() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in reveal() }
    }

    private func reveal() {
        guard let id = cards.focusing else { return }
        proxy.scrollTo(GroupReplyBox.buttonsID(id), anchor: .bottom)
    }
}
#endif

private struct PartView: View {
    let bucket: GroupBucket
    let lines: [SubLine]
    let rows: [SessionRow]
    let now: Date
    let drawn: [SessionRow]
    let focus: FocusState<LandingSpot?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: PanelType.headingGap) {
            Text("\(bucket.label) (\(lines.count))").font(PanelType.heading).foregroundStyle(Color.ghost.foreground).cardLine(0.875, 1.25)
                .accessibilityAddTraits(.isHeader)
            CardList(nodes: lines, rows: rows, now: now, drawn: drawn, focus: focus)
        }
        #if os(macOS)
        .padding(.horizontal, 0.25 * CardType.rem)
        #endif
    }
}

/// The panel's own type and spacing: the page's `.subs`, `.subs-sum`, `.status-part`, `.status-heading` and `.status-note` on a Mac, and the phone's own values on an iPhone.
private enum PanelType {
    #if os(macOS)
    private static let rem = CardType.rem
    static let spacing: CGFloat = 0
    static let pad = EdgeInsets(top: 0.5 * rem, leading: 0.5 * rem, bottom: rem, trailing: 0.5 * rem)
    static let summary = Font.geist(0.8125 * rem, weight: .medium)
    static let summaryPad = EdgeInsets(top: 0.25 * rem, leading: 0.5 * rem, bottom: rem, trailing: 0.5 * rem)
    static let heading = Font.geist(0.875 * rem, weight: .medium)
    static let headingGap = 0.5 * rem
    static let note = Font.geist(0.8125 * rem)
    static let notePad = EdgeInsets(top: 0.5 * rem, leading: 0.5 * rem, bottom: 0.5 * rem, trailing: 0.5 * rem)
    #else
    static let spacing: CGFloat = 14
    static let pad = EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
    static let summary = Font.system(size: 13, weight: .medium)
    static let summaryPad = EdgeInsets()
    static let heading = Font.system(size: 14, weight: .medium)
    static let headingGap: CGFloat = 8
    static let note = Font.callout
    static let notePad = EdgeInsets()
    #endif
}

/// A line that says what just happened, with Undo after an archive.
private struct ToastBar: View {
    let toast: GroupToast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(toast.text).font(.callout).foregroundStyle(toast.problem ? Color.red : .primary).lineLimit(2)
            Spacer(minLength: 4)
            if let undo = toast.undo { Button(toast.problem ? "Retry" : "Undo") { dismiss(); undo() }.linkStyle() }
            Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
    }
}

/// A text with the words "waiting on you" in the warning color, as the page colors them.
struct Words: View {
    let text: String

    var body: some View {
        let parts = GroupRules.splitWaiting(text)
        if parts.words.isEmpty { Text(verbatim: text) } else {
            Text(verbatim: parts.before) + Text(verbatim: parts.words).foregroundColor(GroupTint.color(.needs)).fontWeight(.medium) + Text(verbatim: parts.after)
        }
    }
}

/// The colors the tones are drawn in, as the page draws them (`public/group.css`). The Mac mixes the page's own tokens, ready blue and destructive red, toward the text color
/// the way the page does. A phone keeps the system's red and green.
enum GroupTint {
    static func color(_ tone: GroupTone?) -> Color {
        switch tone {
        case .needs: Color.ghost.warningForeground
        #if os(macOS)
        case .error: Color.ghost.destructive.mix(with: Color.ghost.foreground, by: 0.4)
        case .ready: Color.ghost.ready.mix(with: Color.ghost.foreground, by: 0.3)
        #else
        case .error: Color.red.mix(with: .primary, by: 0.3)
        case .ready: Color.green.mix(with: .primary, by: 0.45)
        #endif
        case .working: Color.ghost.foreground
        case .quiet, .idle, nil: Color.ghost.mutedForeground.mix(with: Color.ghost.foreground, by: 0.2)
        }
    }

    static func fill(_ tone: GroupTone) -> Color {
        switch tone {
        case .needs: Color.ghost.warningMuted
        #if os(macOS)
        case .error: Color.ghost.background.mix(with: Color.ghost.destructive, by: 0.12)
        case .ready: Color.ghost.background.mix(with: Color.ghost.ready, by: 0.12)
        #else
        case .error: Color.red.opacity(0.14)
        case .ready: Color.green.opacity(0.14)
        #endif
        case .working: Color.ghost.muted
        case .quiet, .idle: Color.clear
        }
    }

    #if os(macOS)
    /// The pill's border: the page mixes 40% of the tone into the background, and the warning with its muted fill.
    static func border(_ tone: GroupTone) -> Color {
        switch tone {
        case .needs: Color.ghost.warning.mix(with: Color.ghost.warningMuted, by: 0.45)
        case .ready: Color.ghost.background.mix(with: Color.ghost.ready, by: 0.4)
        case .error: Color.ghost.background.mix(with: Color.ghost.destructive, by: 0.4)
        default: Color.ghost.border
        }
    }
    #endif
}
