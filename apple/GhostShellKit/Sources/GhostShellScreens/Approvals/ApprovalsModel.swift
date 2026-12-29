import GhostShellKit
import Observation
import SwiftUI

/// What one card remembers: what the person typed or picked and whether a decision is in flight.
/// It is looked up by request id, so a card never inherits the state of a different prompt.
@Observable @MainActor
final class ApprovalCardState {
    var busy = false
    var picks: [ApprovalPick] = []
    var inputOpen = false
}

/// The state of the prompts above one chat's composer. Held in `ChatContext.store`, so it lasts one visit.
@Observable @MainActor
final class ApprovalsModel {
    @ObservationIgnored private var states: [String: ApprovalCardState] = [:]
    @ObservationIgnored private let refreshIndex: @MainActor () async -> Void

    init(refreshIndex: @escaping @MainActor () async -> Void) { self.refreshIndex = refreshIndex }

    func state(for requestID: String) -> ApprovalCardState {
        if let held = states[requestID] { return held }
        let fresh = ApprovalCardState()
        states[requestID] = fresh
        return fresh
    }

    /// Forgets the cards whose prompts are gone.
    func keep(_ requestIDs: Set<String>) {
        states = states.filter { requestIDs.contains($0.key) }
    }

    /// The card stays until `approval-resolved`, as the page does. A 410 means the prompt is already gone, so the card goes at once.
    func decide(_ decision: ApprovalDecision, requestID: String, in chat: ChatContext) {
        let state = state(for: requestID)
        guard !state.busy else { return }
        state.busy = true
        let card = chat.status?.pending.first { $0.requestID == requestID }
        Task {
            do {
                let outcome = try await chat.client.decide(sessionID: chat.sessionID, requestID: requestID, decision)
                if var fresh = chat.status {
                    switch outcome {
                    case .answeredElsewhere:
                        fresh.pending.removeAll { $0.requestID == requestID }
                        chat.apply(status: fresh)
                    case .sent(let now):
                        // The reply sets `answering` in case a dropped stream loses its event. An event since the press is newer, so it wins.
                        if let card, let at = fresh.pending.firstIndex(of: card) {
                            fresh.pending[at] = now
                            chat.apply(status: fresh)
                        }
                    case .resolved: break
                    }
                }
                // A linked computer's card can come back unanswered, so from here only its own `answering` locks it.
                if card?.remote != nil { state.busy = false }
            } catch {
                // The page's `decide` shows a failure in the message box notice and only re-enables the buttons (`session.js:384`).
                state.busy = false
                ComposerModel.of(chat, refreshIndex: refreshIndex).notice = error.localizedDescription
            }
        }
    }
}
