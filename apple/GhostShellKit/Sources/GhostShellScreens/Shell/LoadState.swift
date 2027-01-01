import SwiftUI

/// The page's `.load-state`: its words and button centred near the top of an empty thread or the session list, on the pane's background.
struct LoadState<Content: View>: View {
    var background = Color.ghost.background
    @ViewBuilder let content: Content
    private let rem = GhostMetrics.current.rem

    var body: some View {
        VStack(spacing: 0.75 * rem) { content }
            .font(.geist(0.875 * rem, relativeTo: .body)).foregroundStyle(ChatStyle.muted).multilineTextAlignment(.center)
            .frame(maxWidth: ChatStyle.column)
            .padding(.vertical, 3 * rem).padding(.horizontal, 1.5 * rem)
            .padding(.top, rem)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(background.ignoresSafeArea())
    }
}
