import Foundation

extension ChatStatus {
    /// Applies one event from the session's stream. Returns false, and changes nothing, for an event that says nothing about the status.
    @discardableResult
    public mutating func apply(_ event: ChatEvent) -> Bool {
        switch event {
        case .status(let fresh): self = fresh
        case .state(let state): self.state = state
        case .approval(let prompt):
            // A linked computer's card is sent again as its answer travels, so it keeps its place.
            if prompt.remote != nil, let at = pending.firstIndex(where: { $0.requestID == prompt.requestID }) { pending[at] = prompt }
            else { pending = pending.filter { $0.requestID != prompt.requestID } + [prompt] }
        case .approvalResolved(let id): pending = pending.filter { $0.requestID != id }
        case .hold(let hold): holds = holds.filter { $0.id != hold.id } + [hold]
        case .holdEnded(let id, _, _, _): holds = holds.filter { $0.id != id }
        case .held(let list, _): held = list
        case .mode(let mode): self.mode = mode
        case .model(let model): (self.model, shownModel) = (model, model)
        case .effort(let effort): self.effort = effort
        case .fast(let fast): self.fast = fast
        case .remote(let remote): self.remote = remote
        case .process(let now, let on, let held): (running, account, jobs) = (now, on, held)
        case .exit: (running, state, pending, holds, jobs) = (false, .idle, [], [], 0)
        case .delta, .think, .work, .outside, .subagents, .changed, .turnEnd, .error, .terminal, .other: return false
        }
        return true
    }
}
