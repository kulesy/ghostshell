import GhostShellKit
import SwiftUI

/// The prompts waiting on this chat, oldest first, above the composer. The stack grows to the chat's height and scrolls past it, as the page's dock does.
struct ApprovalPrompts: View {
    let chat: ChatContext
    @Environment(\.chatHeight) private var chatHeight
    @State private var firstCard: CGFloat = 0

    #if os(macOS)
    // The page's 0.5rem over the cards and, with the composer's own 0.5rem, its 0.75rem under them.
    private static let topPadding = 0.5 * GhostMetrics.current.rem
    private static let bottomPadding = 0.25 * GhostMetrics.current.rem
    #else
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 10
    #endif

    var body: some View {
        let model = chat.store(ApprovalsModel.self) { ApprovalsModel() }
        let pending = chat.status?.pending ?? []
        let cap = max(chatHeight, 120)
        if !pending.isEmpty {
            VStack(spacing: 0) {
                // The floor keeps the oldest card whole, buttons included, against a tall draft and chips. A tall card stops at 15rem so it cannot push the composer off.
                HuggingScroll(minHeight: min(firstCard + Self.topPadding + Self.bottomPadding, 15 * GhostMetrics.current.rem), maxHeight: cap) {
                    VStack(spacing: 10) {
                        ForEach(pending) { prompt in
                            ApprovalCard(prompt: prompt, chat: chat, model: model).id(prompt.requestID)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if prompt.requestID == pending.first?.requestID { firstCard = $0 } }
                        }
                    }
                    .frame(maxWidth: ChatStyle.column)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16).padding(.top, Self.topPadding).padding(.bottom, Self.bottomPadding)
                }
            }
            .background(ChatStyle.dock)
            // Under the composer's 1, so a composer holding chips takes its room first and the stack scrolls in what is left. Over the thread's 0.
            .layoutPriority(0.5)
            .onChange(of: pending.map(\.requestID)) { _, ids in model.keep(Set(ids)) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Waiting for your answer")
        }
    }
}

/// Picks the card for a prompt by what it asks.
private struct ApprovalCard: View {
    let prompt: PendingApproval
    let chat: ChatContext
    let model: ApprovalsModel

    var body: some View {
        let state = model.state(for: prompt.requestID)
        switch Approvals.kind(of: prompt) {
        case .question: QuestionCard(prompt: prompt, chat: chat, model: model, state: state)
        case .plan, .permission: PermissionCard(prompt: prompt, chat: chat, model: model, state: state)
        }
    }
}
