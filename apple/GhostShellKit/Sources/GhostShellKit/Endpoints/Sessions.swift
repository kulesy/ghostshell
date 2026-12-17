import Foundation

// Session endpoints. A new area is a new file here, as an extension of GhostShellClient, so sessions working in parallel never share a file.
extension GhostShellClient {
    /// The session index. See SessionIndex for what it holds.
    public func sessionIndex() async throws -> SessionIndex {
        try await get("api/sessions")
    }

    /// Archived sessions, newest archived first, or those of one group or section. Search reads these. Opening one does not unarchive it.
    public func archivedSessions(group: String? = nil) async throws -> [SessionRow] {
        let list: ArchivedList = try await get("api/archived", query: group.map { [URLQueryItem(name: "group", value: $0)] } ?? [])
        return list.archived
    }

    /// The pull requests each session links, as `owner/repo#7969`, and whether the server is still reading them. Search finds a session by its pull request number.
    public func pullLinks() async throws -> PullLinks {
        try await get("api/pull-links")
    }

    /// The list, kept up to date. It reads `api/sessions` and never a session's own stream.
    public nonisolated func indexFeed() -> SessionIndexFeed {
        SessionIndexFeed { [self] in try await self.get("api/sessions", keepsWords: true) }
    }

    /// One session's live events: `status`, `subagents`, `terminal`, `changed`, `outside` and the chat's own.
    ///
    /// NOTE: [7 Nov 2026] EK - Opening this stream marks the session read on the server. Open it only for the session on screen.
    public nonisolated func eventStream(sessionID: String) -> EventStream {
        EventStream { [self] in
            guard !sessionID.isEmpty, !sessionID.contains("/") else { throw GhostShellError.badPath(sessionID) }
            return try await self.openStream("api/sessions/\(sessionID)/events")
        }
    }
}

private struct ArchivedList: Decodable, Sendable {
    let archived: [SessionRow]
    private enum Key: String, CodingKey { case archived }
    init(from decoder: Decoder) throws { archived = lossy(try decoder.container(keyedBy: Key.self), .archived) }
}

/// The body of `api/pull-links`: a session's id to its links.
public struct PullLinks: Sendable, Equatable, Decodable {
    public var links: [String: [String]]
    public var reading: Bool

    private enum Key: String, CodingKey { case links, reading }
    public init(links: [String: [String]] = [:], reading: Bool = false) { (self.links, self.reading) = (links, reading) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        links = (try? c.decode([String: [String]].self, forKey: .links)) ?? [:]
        reading = (try? c.decode(Bool.self, forKey: .reading)) ?? false
    }
}
