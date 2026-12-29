import GhostShellKit
import SwiftUI

// Ported from Elsewhere and FarDock in public/ui/chat.js. Change them together.

/// What stands where the thread would for a session on a linked computer, which has no chat here: where it runs, and the link to it.
struct ElsewhereView: View {
    let remote: RemoteHost
    private static let k = GhostMetrics.current.scale

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel
            ScrollView { panel }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ghost.background.ignoresSafeArea())
    }

    private var panel: some View {
        VStack(spacing: 16 * Self.k) {
            VStack(spacing: 8 * Self.k) {
                PageIcon(.laptop, size: 20 * Self.k)
                    .frame(width: 40 * Self.k, height: 40 * Self.k)
                    .background(Color.ghost.muted, in: GhostShape(GhostRadius.md))
                Text(verbatim: LinkedRules.elsewhereTitle(remote)).font(ChatStyle.body).fontWeight(.medium).foregroundStyle(Color.ghost.foreground)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: LinkedRules.elsewhereDescription(remote)).font(ChatStyle.body).foregroundStyle(ChatStyle.muted)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            if let url = LinkedRules.page(remote.url) {
                Button("Open on claude.ai") { ChatLinks.openInBrowser(.web(url)) }
                    .buttonStyle(.ghost(.primary))
                    .accessibilityAddTraits(.isLink)
            }
        }
        .padding(24 * Self.k)
        .frame(maxWidth: 24 * 16 * Self.k)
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
