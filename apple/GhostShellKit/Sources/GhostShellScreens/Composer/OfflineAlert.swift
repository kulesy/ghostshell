import GhostShellKit
import SwiftUI

/// The page's question when the linked computer is offline: Start on this Mac or Cancel, or only Close. It destroys nothing, so neither button is destructive.
struct OfflineAlert: ViewModifier {
    @Binding var question: OfflineQuestion?
    let start: (OfflineQuestion) -> Void

    /// On the Mac, Return cancels, as on the page, so pressing it twice in the message box never starts the session on the wrong computer.
    #if os(macOS)
    private let cancelKey: KeyboardShortcut? = .defaultAction
    private let startKey: KeyboardShortcut? = nil
    #else
    private let cancelKey: KeyboardShortcut? = nil
    private let startKey: KeyboardShortcut? = .defaultAction
    #endif

    func body(content: Content) -> some View {
        content.alert(question?.heading ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
            Button(asked.action == nil ? "Close" : "Cancel", role: .cancel) {}.keyboardShortcut(cancelKey)
            if let action = asked.action { Button(action) { start(asked) }.keyboardShortcut(startKey) }
        } message: { asked in
            Text(verbatim: asked.detail)
        }
    }
}
