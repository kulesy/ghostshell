import Foundation

// The linked computer routes in server.mjs: the list of computers online, and the one a project runs on.

extension GhostShellClient {
    /// The computers online now. The Mac starts a CLI to ask, which can take up to half a minute.
    public func computers() async throws -> ComputerList {
        try decode(try await data("GET", "api/computers", timeout: 45))
    }

    /// Has a project's new sessions run on a computer from `computers()`, or back on this Mac with nil.
    public func setRunsOn(project: String, computer: String?) async throws {
        let body = try JSONEncoder().encode(RunsOnBody(id: try pathID(project), computer: computer))
        _ = try await data("POST", "api/layout/runs-on", body: body, contentType: "application/json", timeout: 45)
    }
}

private struct RunsOnBody: Encodable, Sendable {
    var id: String
    var computer: String?

    private enum Key: String, CodingKey { case id, computer }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id)
        // The server takes null for this Mac and refuses a missing key, so it is always sent.
        try c.encode(computer, forKey: .computer)
    }
}
