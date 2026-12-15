import Foundation

/// A subagent as the chat last heard of it, with the moment a running one began by this app's own clock, since the server sends only how long it ran.
public struct HeardAgent: Hashable, Sendable, Identifiable {
    public var agent: Subagent
    public var since: Date?
    public var id: String { agent.id }

    public func elapsed(at now: Date = Date()) -> Int {
        if agent.state == .running, let since { return max(0, Int(now.timeIntervalSince(since) * 1000)) }
        return max(0, agent.ms)
    }
}

public enum ChatAgents {
    /// A later report can only move a running agent's start earlier, so a slow one never steps its timer back.
    public static func heard(before: [HeardAgent], list: [Subagent], now: Date = Date()) -> [HeardAgent] {
        let was = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        return list.map { agent in
            guard agent.state == .running else { return HeardAgent(agent: agent, since: nil) }
            let since = now.addingTimeInterval(-Double(max(0, agent.ms)) / 1000)
            if let old = was[agent.id], old.agent.state == .running, let earlier = old.since { return HeardAgent(agent: agent, since: min(earlier, since)) }
            return HeardAgent(agent: agent, since: since)
        }
    }

    /// Running agents first, the newest start first, then the finished ones, the newest end first.
    public static func parts(_ agents: [HeardAgent]) -> (running: [HeardAgent], finished: [HeardAgent]) {
        let running = agents.filter { $0.agent.state == .running }.sorted { ($0.agent.startedAt ?? 0) > ($1.agent.startedAt ?? 0) }
        let finished = agents.filter { $0.agent.state != .running }.sorted { ($0.agent.endedAt ?? $0.agent.startedAt ?? 0) > ($1.agent.endedAt ?? $1.agent.startedAt ?? 0) }
        return (running, finished)
    }

    /// "2 running, 5 finished", with a part left out when it is none.
    public static func summaryLine(_ agents: [HeardAgent]) -> String {
        let (running, finished) = parts(agents)
        return [running.isEmpty ? nil : "\(running.count) running", finished.isEmpty ? nil : "\(finished.count) finished"].compactMap { $0 }.joined(separator: ", ")
    }

    /// The tab is offered once the server sends the list and the chat has had a helper.
    public static func tabOffered(_ features: SessionFeatures?, _ agents: [HeardAgent]) -> Bool { features?.subagents == true && !agents.isEmpty }

    /// The header button's name carries the counts, since its running mark is colour alone.
    public static func buttonName(_ agents: [HeardAgent]) -> String { "Subagents: \(summaryLine(agents))" }

    public static func finishedLabel(_ count: Int) -> String { "Finished (\(count))" }

    /// The ids that stopped running between two lists, which is when a card leaves Running for Finished.
    public static func movedToFinished(before: [HeardAgent], agents: [HeardAgent]) -> [String] {
        let was = Set(before.filter { $0.agent.state == .running }.map(\.id))
        return agents.filter { $0.agent.state != .running && was.contains($0.id) }.map(\.id)
    }

    /// The Finished fold opens when a card that was open or had focus has just moved into it, or the card would vanish from under the reader.
    public static func foldMustOpen(moved: [String], opened: Set<String>, focused: String?) -> Bool {
        moved.contains { opened.contains($0) || $0 == focused }
    }

    /// An open card is read again only while its subagent runs and its tab is on show.
    public static func pollsDetail(open: Bool, active: Bool, state: Subagent.State) -> Bool { open && active && state == .running }

    public static func stateWord(_ state: Subagent.State) -> String {
        switch state {
        case .running: "Running"
        case .done: "Done"
        case .stopped: "Stopped"
        case .failed: "Failed"
        case .other(let word): word.prefix(1).uppercased() + word.dropFirst()
        }
    }
}
