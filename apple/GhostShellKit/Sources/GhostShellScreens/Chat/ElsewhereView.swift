import GhostShellKit
import SwiftUI

// Ported from Elsewhere and FarDock in public/ui/chat.js. Change them together.

/// What stands where the thread would for a session on a linked computer, which has no chat here: where it runs, and the link to it.
struct ElsewhereView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.windowHeight) private var windowHeight
    let remote: RemoteHost
    let chat: ChatContext
    private static let k = GhostMetrics.current.scale

    var body: some View {
        let composer = ComposerModel.of(chat, refreshIndex: { [app] in await app.refreshIndex() })
        // What the page draws its dock for: a card, or the composer's notice.
        let docked = !(chat.status?.pending ?? []).isEmpty || !composer.notice.isEmpty
        let short = LinkedRules.elsewhereShort(windowHeight: windowHeight, docked: docked)
        ViewThatFits(in: .vertical) {
            panel(short: short)
            ScrollView { panel(short: short) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(GhostCorner(GhostMetrics.current.lg).strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        .padding(8 * Self.k)
        .background(Color.ghost.background.ignoresSafeArea())
    }

    private func panel(short: Bool) -> some View {
        VStack(spacing: (short ? 8 : 24) * Self.k) {
            VStack(spacing: 8 * Self.k) {
                if !short {
                    PageIcon(.laptop, size: 24 * Self.k).foregroundStyle(Color.ghost.foreground)
                        .frame(width: 40 * Self.k, height: 40 * Self.k)
                        .background(Color.ghost.muted, in: GhostCorner(GhostMetrics.current.lg))
                        .padding(.bottom, 8 * Self.k).accessibilityHidden(true)
                    Text(verbatim: LinkedRules.elsewhereTitle(remote)).font(.geist(18 * Self.k, weight: .medium, relativeTo: .title3)).tracking(-0.45 * Self.k)
                        .foregroundStyle(Color.ghost.foreground).accessibilityAddTraits(.isHeader)
                }
                Text(verbatim: LinkedRules.elsewhereDescription(remote)).font(ChatStyle.body).ghostLeading(14 * Self.k, 1.625).foregroundStyle(ChatStyle.muted)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 24 * 16 * Self.k)
            if let url = LinkedRules.page(remote.url) {
                Button("Open on claude.ai") { ChatLinks.openInBrowser(.web(url)) }
                    .buttonStyle(.ghost(.primary))
                    .accessibilityAddTraits(.isLink)
            }
        }
        .padding((short ? 8 : 24) * Self.k)
        .frame(maxWidth: .infinity)
    }
}

/// The composer's notice, which a session with no message box still has to show, such as why an answer did not go.
struct ElsewhereNotice: View {
    @Environment(AppModel.self) private var app
    let chat: ChatContext

    var body: some View {
        let composer = ComposerModel.of(chat, refreshIndex: { [app] in await app.refreshIndex() })
        if !composer.notice.isEmpty {
            DockNotice(text: composer.notice)
                .frame(maxWidth: ChatStyle.column)
                .padding(.horizontal, ChatStyle.threadInset).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(ChatStyle.dock)
        }
    }
}
