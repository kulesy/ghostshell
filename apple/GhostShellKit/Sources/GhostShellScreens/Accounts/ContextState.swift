import Foundation
import GhostShellKit
import Observation

/// One chat's context figure and plan rows. It reads with a POST, never the chat's events stream, which would mark the chat read.
@Observable @MainActor
final class ContextState {
    private(set) var figure: ContextFigure?
    private(set) var plan: PlanReply?
    private(set) var mcp: McpList?
    /// The server being reloaded, which goes on if the popover is closed, and the words of a refusal, which stay under the server that was reloaded.
    private(set) var reloading: String?
    private(set) var problem: McpProblem?
    /// The total a full count failed at, so a failing count is not asked for again until the total moves.
    private(set) var failedAt: Int?
    private var lastCall = Date.distantPast
    private var asked = 0
    private var drawn = 0

    static let spacing: TimeInterval = 5

    /// Reads the figure, at most once every five seconds unless `throttled` is off. A caller that is cancelled while it waits is replaced by the newer one, which is the trailing call.
    /// A cancelled ask records nothing. A full count that was overtaken by a newer reply is asked once more, as the page does.
    func refresh(_ client: GhostShellClient, sessionID: String, detail: ContextDetail, throttled: Bool = true) async {
        let wait = Self.spacing - Date().timeIntervalSince(lastCall)
        if throttled, wait > 0, !(await pause(wait)) { return }
        lastCall = Date()
        var retry = detail == .full
        while true {
            asked += 1
            let ticket = asked
            let reply: ContextFigure
            do { reply = try await client.context(sessionID: sessionID, detail: detail) } catch is CancellationError { return } catch {
                if detail == .full { failedAt = figure?.total }
                return
            }
            if ticket > drawn {
                drawn = ticket
                figure = mergeContext(held: figure, reply: reply, detail: detail)
                // The popover compares against the figure it shows, which may be the held process figure.
                if detail == .full { failedAt = figure?.categories == nil ? figure?.total : nil }
                return
            }
            if !retry {
                if detail == .full, figure?.categories == nil { failedAt = figure?.total }
                return
            }
            retry = false
        }
    }

    func loadPlan(_ client: GhostShellClient, sessionID: String) async {
        plan = try? await client.plan(sessionID: sessionID)
    }

    /// A failed ask drops the section until the next open asks again, as the page does.
    func loadMcp(_ client: GhostShellClient, sessionID: String) async {
        let list = try? await client.mcp(sessionID: sessionID)
        if !Task.isCancelled { mcp = list }
    }

    /// A refusal says its words under the server and reads the list again, because the refusal does not carry it.
    func reload(_ name: String, client: GhostShellClient, sessionID: String) async {
        reloading = name
        problem = nil
        defer { reloading = nil }
        do {
            mcp = try await client.reloadMcp(sessionID: sessionID, name: name)
        } catch {
            problem = McpProblem(name: name, text: error.localizedDescription)
            if let list = try? await client.mcp(sessionID: sessionID) { mcp = list }
        }
    }

    /// A popover opened again asks for the parts afresh, so a failure from before is forgotten.
    func close() {
        plan = nil
        failedAt = nil
        if reloading == nil { problem = nil }
    }
}

struct McpProblem: Equatable {
    var name: String
    var text: String
}
