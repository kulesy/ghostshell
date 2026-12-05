import Foundation

// NOTE: [3 Dec 2026] EK - This mirrors what `detail` in lib/subagents.mjs sends from the `subagents/<id>` route of server.mjs. Nothing there names this file, so check both when either moves.

/// One thing a subagent did: a tool call or a piece of text, as a line.
public struct SubagentStep: Hashable, Sendable, Decodable {
    public enum Kind: Hashable, Sendable { case tool, text }

    public var kind: Kind
    public var label: String
    public var at: Date?

    private enum Key: String, CodingKey { case kind, label, at }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        kind = (c.value(.kind) as String?) == "tool" ? .tool : .text
        label = c.value(.label) ?? ""
        at = c.millis(.at)
    }
    public init(kind: Kind, label: String, at: Date? = nil) { (self.kind, self.label, self.at) = (kind, label, at) }
}

/// A subagent's recent steps and, once it has ended, its reply.
public struct SubagentDetail: Hashable, Sendable, Decodable {
    public var steps: [SubagentStep]
    public var reply: String

    private enum Key: String, CodingKey { case steps, reply }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        steps = c.list(.steps)
        reply = c.value(.reply) ?? ""
    }
    public init(steps: [SubagentStep] = [], reply: String = "") { (self.steps, self.reply) = (steps, reply) }
}

extension GhostShellClient {
    /// What one subagent of a chat has done lately. The server answers 404 for one it cannot find.
    public func subagentDetail(sessionID: String, agentID: String) async throws -> SubagentDetail {
        try await get("api/sessions/\(try pathID(sessionID))/subagents/\(try pathID(agentID))")
    }
}
