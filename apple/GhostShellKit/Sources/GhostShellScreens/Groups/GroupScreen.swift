import GhostShellKit
import SwiftUI

/// The own chat of a group or of one of Home's built-in sections, with the Sub sessions panel that lists the group's sessions as cards.
struct GroupScreen: View {
    @Environment(AppModel.self) private var app
    let id: String
    @State private var booked: String?
    @State private var problem = ""
    @State private var attempt = 0
    @State private var showPanel = false

    var body: some View {
        let pane = GroupRules.pane(app.index, id)
        Group {
            switch pane {
            case .unloaded: Stub(title: "Sessions did not load", text: "GhostShell could not be reached. This opens when the list does.", kind: kind)
            case .unsupported(let kind):
                Stub(title: "Restart GhostShell to talk to a \(kind.lowercased())",
                     text: "This GhostShell started before \(kind == "Group" ? "groups" : "sections") had sessions of their own. Restart it to open one.", kind: kind)
            case .missing(let kind):
                Stub(title: "\(kind) not found", text: (kind == "Group" ? "It may have been deleted. " : "") + "Pick another from the list.", kind: kind)
            case .ready(let target): ready(target)
            }
        }
        .navigationTitle(title(pane))
        #if os(iOS)
        // A large title collapses as the thread scrolls, which resizes the thread and moves it again, so a chat on iOS 26 never settles.
        // See https://github.com/kulesy/ghostshell/issues/148.
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var kind: String { GroupRules.sectionName(id) == nil ? "Group" : "Section" }

    private func title(_ pane: GroupPane) -> String {
        if case .ready(let target) = pane { return target.name }
        return "\(kind) session"
    }

    @ViewBuilder private func ready(_ target: GroupTarget) -> some View {
        if let session = target.chat?.id ?? booked {
            GroupLayout(target: target, session: session, showPanel: $showPanel)
        } else {
            Stub(title: problem.isEmpty ? "Opening the session" : "Could not open the session", text: problem.isEmpty ? "Getting \(target.name) ready." : problem, kind: kind,
                 retry: problem.isEmpty ? nil : { attempt += 1 })
                .task(id: attempt) { await book() }
        }
    }

    /// A group not yet opened is given its session first, which starts no process. The list brings the id on its next poll, and the chat opens now.
    private func book() async {
        guard let client = app.client else { return }
        problem = ""
        do { booked = try await client.groupSession(id) } catch { problem = error.localizedDescription }
    }
}

/// A pane with no chat in it: why, and a way to try again.
private struct Stub: View {
    #if os(iOS)
    @Environment(AppModel.self) private var app
    #endif
    let title: String
    let text: String
    let kind: String
    var retry: (() -> Void)?

    #if os(macOS)
    private static let rem = GhostMetrics.current.rem

    /// The page's stub: the chat head with the kind, and the dashed empty state under it.
    var body: some View {
        VStack(spacing: 0) {
            Text("\(kind) session").font(.geist(Self.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Self.rem).padding(.vertical, 0.65 * Self.rem)
                .overlay(alignment: .bottom) { Hairline() }
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 1.5 * Self.rem) {
                VStack(spacing: 0.5 * Self.rem) {
                    PageIcon(.messageSquare, size: 1.5 * Self.rem).foregroundStyle(Color.ghost.foreground)
                        .frame(width: 2.5 * Self.rem, height: 2.5 * Self.rem)
                        .background(Color.ghost.muted, in: GhostShape(GhostRadius.lg))
                        .padding(.bottom, 0.5 * Self.rem).accessibilityHidden(true)
                    Text(title).font(.geist(1.125 * Self.rem, weight: .medium)).tracking(-0.025 * 1.125 * Self.rem).foregroundStyle(Color.ghost.foreground)
                    Text(text).font(.geist(0.875 * Self.rem)).lineSpacing(0.25 * 0.875 * Self.rem).foregroundStyle(Color.ghost.mutedForeground)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 24 * Self.rem)
                if let retry { Button("Try again", action: retry).buttonStyle(.ghost(.outline)).frame(maxWidth: 24 * Self.rem) }
            }
            .padding(1.5 * Self.rem)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(GhostShape(GhostRadius.lg).strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .padding(0.5 * Self.rem)
        }
        .background(Color.ghost.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar(removing: .title)
        .accessibilityElement(children: .contain)
    }
    #else
    var body: some View {
        #if os(iOS)
        // As the page does, the pane has the chat's head, with the kind for a title and no tools.
        VStack(spacing: 0) {
            PhoneHeader(goBack: { app.navigator.clear() }) { PhoneTitle(text: "\(kind) session", identifier: "chat-title") } tools: { EmptyView() }
            notice
        }
        #else
        notice
        #endif
    }

    private var notice: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left").font(.system(size: 28)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            if let retry { Button("Try again", action: retry).padding(.top, 4) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
    #endif
}

/// The chat and the panel. On the Mac the panel is the chat's own side panel, so this is the chat. A phone shows the chat or the panel, opened from the chat's head.
// NOTE: [8 Nov 2026] EK - The Mac's picker is not a toolbar item. Next to ChatScreen's own toolbar it made AppKit throw while registering a separator, which crashed the app.
private struct GroupLayout: View {
    let target: GroupTarget
    let session: String
    @Binding var showPanel: Bool
    #if os(iOS)
    @Environment(AppModel.self) private var app
    @State private var cards: GroupCards?
    @Environment(\.horizontalSizeClass) private var sizeClass
    // Whether the panel covers the chat. A phone in landscape is compact but wide enough for both, so it keeps its bar.
    @State private var narrowPane = true
    private var covers: Bool { sizeClass == .compact && narrowPane }

    private static let panelWidth: CGFloat = 320
    private static let both: CGFloat = 680
    #endif

    var body: some View {
        #if os(iOS)
        GeometryReader { box in
            column(narrow: box.size.width < Self.both)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < Self.both } action: { narrowPane = $0 }
        .onAppear { if cards == nil { cards = GroupCards.of(app) } }
        #else
        ChatScreen(sessionID: session, title: target.name, groupKind: target.kind)
        #endif
    }

    #if os(iOS)
    private func column(narrow: Bool) -> some View {
        VStack(spacing: 0) {
            if covers && showPanel {
                // The panel has the page's own head in place of the chat's.
                SubSessionsHeader { showPanel = false }
                    .toolbar(.hidden, for: .navigationBar)
                    .swipeBackOff()
                Divider()
            }
            HStack(spacing: 0) {
                if !(narrow && showPanel) {
                    ChatScreen(sessionID: session, title: target.name, groupKind: target.kind, groupID: target.id)
                        .environment(\.groupSubs, GroupSubs(cards: cards, open: openPanel))
                }
                if showPanel || !narrow { panel(narrow: narrow) }
            }
        }
    }

    private var openPanel: (@MainActor @Sendable () -> Void)? {
        if !covers { return nil }
        return { showPanel = true }
    }

    @ViewBuilder private func panel(narrow: Bool) -> some View {
        if let cards {
            if !narrow { Divider() }
            SubSessionsPanel(target: target, chat: session, cards: cards)
                .frame(width: narrow ? nil : Self.panelWidth)
                .frame(maxWidth: narrow ? .infinity : Self.panelWidth)
        }
    }
    #endif
}

#if os(iOS)
/// The page's panel header on a phone: the Sub sessions tab on the left, and a close button on the right.
struct SubSessionsHeader: View {
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Label("Sub sessions", systemImage: "list.bullet.indent")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.ghost.foreground)
                .padding(.horizontal, 10)
                .frame(height: 44)
                .background(Color.ghost.muted, in: GhostShape(GhostRadius.md))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 16)).foregroundStyle(Color.ghost.foreground).phoneIconTouch()
            }
            .accessibilityLabel("Close panel")
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(minHeight: 54)
    }
}
#endif
