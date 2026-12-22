import SwiftUI

/// A note that says what just happened, as the page's toast does for Copy. The window's toast shows it.
struct ChatToast: Sendable {
    var text: String
    var problem = false
}

extension EnvironmentValues {
    /// Shows a toast over the chat. Nil outside a chat, where a Copy button says it on its own label instead.
    @Entry var chatToast: (@MainActor @Sendable (ChatToast) -> Void)? = nil
}
