import SwiftUI

/// A note that says what just happened, as the page's toast does for Copy: it shows for two seconds and goes.
struct ChatToast: Identifiable, Equatable, Sendable {
    let id = UUID()
    var text: String
    var problem = false
}

extension EnvironmentValues {
    /// Shows a toast over the chat. Nil outside a chat, where a Copy button says it on its own label instead.
    @Entry var chatToast: (@MainActor @Sendable (ChatToast) -> Void)? = nil
}

/// The page's `[data-sonner-toast]`: a card with a 1pt border and a soft shadow, at the foot of the screen on a phone and at its right corner on the Mac.
struct ChatToastCard: View {
    let toast: ChatToast

    var body: some View {
        HStack(spacing: 6) {
            if toast.problem {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.ghost.warningForeground)
            }
            Text(verbatim: toast.text).font(.geist(13 * GhostMetrics.current.scale, weight: .medium, relativeTo: .footnote)).foregroundStyle(Color.ghost.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        #if os(macOS)
        .frame(width: 356)
        #endif
        .background(Color.ghost.popover, in: GhostShape(GhostRadius.base))
        .overlay(GhostShape(GhostRadius.base).strokeBorder(Color.ghost.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
        .accessibilityElement(children: .combine)
    }
}
