import GhostShellKit
import SwiftUI

/// The page's question when the linked computer is offline: Start on this Mac or Cancel, or only Close. It destroys nothing, so neither button is destructive.
struct OfflineAlert: ViewModifier {
    @Binding var question: OfflineQuestion?
    let start: (OfflineQuestion) -> Void

    func body(content: Content) -> some View {
        content.alert(question?.heading ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
            Button(asked.action == nil ? "Close" : "Cancel", role: .cancel) {}
            if let action = asked.action { Button(action) { start(asked) }.keyboardShortcut(.defaultAction) }
        } message: { asked in
            Text(verbatim: asked.detail)
        }
    }
}
