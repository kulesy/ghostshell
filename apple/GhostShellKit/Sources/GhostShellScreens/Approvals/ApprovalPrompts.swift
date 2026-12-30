import GhostShellKit
import SwiftUI

/// The prompts waiting on this chat, oldest first, above the composer. The stack grows to the chat's height and scrolls past it, as the page's dock does.
struct ApprovalPrompts: View {
    let chat: ChatContext
    @Environment(AppModel.self) private var app
    @Environment(\.chatHeight) private var chatHeight
    @Environment(\.threadHeight) private var threadHeight
    @State private var dockHeight: CGFloat = 0

    #if os(macOS)
    // The page's 0.5rem over the cards and, with the composer's own 0.5rem, its 0.75rem under them.
    private static let topPadding = 0.5 * GhostMetrics.current.rem
    private static let bottomPadding = 0.25 * GhostMetrics.current.rem
    #else
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 10
    #endif

    var body: some View {
        let model = chat.store(ApprovalsModel.self) { ApprovalsModel(refreshIndex: { [app] in await app.refreshIndex() }) }
        let pending = chat.status?.pending ?? []
        #if os(macOS)
        let room = threadHeight + dockHeight
        let cap = max(chatHeight, 120)
        // As on the page, a question's card keeps its height and the message box gives way. A permission card's buttons stay in view above the box instead.
        let keepsCards = Approvals.dockKeepsCardHeight(pending)
        #else
        // The phone's safe areas and taller composer leave less room than the page at the same size, so the thread keeps a few lines above a tall card.
        // A short room, such as one under the keyboard, gives the card first claim, so its buttons stay in view.
        let shared = threadHeight + dockHeight
        let room = max(shared - 8 * GhostMetrics.current.rem, min(shared, Self.topPadding + Self.bottomPadding + ChatStyle.cardChrome + 60))
        let cap = max(min(chatHeight, room), 120)
        let keepsCards = false
        #endif
        if !pending.isEmpty {
            VStack(spacing: 0) {
                // The floor shows a card's title and the start of its body, so a tall draft and chips cannot squeeze the card out. The composer keeps its room and the stack scrolls.
                HuggingScroll(minHeight: keepsCards ? .infinity : 180 * GhostMetrics.current.scale, maxHeight: cap) {
                    VStack(spacing: ChatStyle.dockGap) {
                        ForEach(pending) { prompt in
                            ApprovalCard(prompt: prompt, chat: chat, model: model).id(prompt.requestID)
                        }
                    }
                    .frame(maxWidth: ChatStyle.column)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16).padding(.top, Self.topPadding).padding(.bottom, Self.bottomPadding)
                    // The dock and the thread share one room, so a short room caps each card's body and its buttons stay in view.
                    .environment(\.approvalBodyCap, keepsCards ? .infinity : max(room - Self.topPadding - Self.bottomPadding - ChatStyle.cardChrome, 60))
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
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
