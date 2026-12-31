import Foundation

// NOTE: [15 Dec 2026] EK - These rules mirror landedRuns, pendingBangs and runOfItem in public/ui/terminal-rules.js, which test/terminal-rules.test.mjs pins.
// A run is named by its key, because a run the server has not answered yet has no id.

extension TerminalRules {
    /// A bash item is written after the command ran, and a little clock difference should not hide that.
    static let bangSlack = 2000.0

    private static func sameCommand(_ a: String, _ b: String) -> Bool { jsTrim(a) == jsTrim(b) }

    private static func bashItems(_ items: [ChatItem]) -> [(command: String, wrote: Double?)] {
        items.compactMap { item in
            guard case .bash(let bash) = item.body else { return nil }
            return (bash.command, item.at.map { $0.timeIntervalSince1970 * 1000 })
        }
    }

    private static func fits(_ run: TerminalRun, _ command: String, _ wrote: Double?) -> Bool {
        run.source == TerminalSource.bang.rawValue && sameCommand(run.command, command) && (wrote.map { run.startedAt <= $0 + bangSlack } ?? true)
    }

    /// The keys of the runs started with ! that the transcript already holds. Each bash item takes the earliest run with its command that started
    /// before the item was written, and a run is taken once.
    public static func landedRuns(_ runs: [TerminalRun], items: [ChatItem]) -> Set<String> {
        var taken = Set<String>()
        for item in bashItems(items) {
            if let run = runs.first(where: { !taken.contains($0.key) && fits($0, item.command, item.wrote) }) { taken.insert(run.key) }
        }
        return taken
    }

    /// The runs started with ! that the transcript does not hold yet. With earlier messages not loaded, a run that began before the oldest item on show may be in them.
    /// A run in `held`, the messages a restart is keeping, is drawn there.
    public static func pendingBangs(runs: [TerminalRun], items: [ChatItem], held: [HeldMessage] = [], hasEarlier: Bool) -> [TerminalRun] {
        let bangs = runs.filter { $0.source == TerminalSource.bang.rawValue }
        if bangs.isEmpty { return bangs }
        let landed = landedRuns(bangs, items: items)
        let times = items.compactMap { $0.at.map { $0.timeIntervalSince1970 * 1000 } }
        let oldest = hasEarlier ? (times.min() ?? -Double.infinity) : -Double.infinity
        let pending = bangs.filter { !landed.contains($0.key) && $0.startedAt >= oldest }
        let waiting = landedRuns(pending, items: held.flatMap(\.items))
        return pending.filter { !waiting.contains($0.key) }
    }

    /// The run in the panel that a bash item came from: the latest run with its command that started before it.
    public static func runOfItem(_ runs: [TerminalRun], command: String, at: Date?) -> TerminalRun? {
        let wrote = at.map { $0.timeIntervalSince1970 * 1000 }
        return runs.last { fits($0, command, wrote) }
    }
}
