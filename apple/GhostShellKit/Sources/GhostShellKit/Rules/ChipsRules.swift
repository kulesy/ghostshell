import Foundation

// NOTE: [19 Dec 2026] EK - This file ports public/ui/chips-rules.js, which names it in turn. A change to a sentence or rule in one needs the same change in the other.

/// The heading of the group of chips whose chat this Mac no longer has.
public let goneChatWords = "Chat no longer on this Mac"

/// The chips made by one chat, as one group of the Chips page. `id` is nil for the chats that are gone, which stand together and cannot be opened.
public struct ChipGroup: Hashable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String
    public var sessionID: String?
    public var title: String
    public var gone: Bool
    public var chips: [ChipRecord]
}

/// The chips in groups by the chat that made them, the group with the newest chip first and each group's chips newest first. A chip with no time sorts last.
public func groupChips(_ chips: [ChipRecord]) -> [ChipGroup] {
    // A key no chat id can be, since the chats that are gone share one group.
    let goneKey = "\u{0}gone"
    var order: [String] = []
    var groups: [String: ChipGroup] = [:]
    for chip in chips {
        let key = chip.makerGone ? goneKey : chip.sessionId
        if groups[key] == nil {
            order.append(key)
            let title = chip.makerGone ? goneChatWords : ((chip.makerTitle ?? "").isEmpty ? "Untitled" : chip.makerTitle!)
            groups[key] = ChipGroup(key: key, sessionID: chip.makerGone ? nil : chip.sessionId, title: title, gone: chip.makerGone, chips: [])
        }
        groups[key]?.chips.append(chip)
    }
    func time(_ chip: ChipRecord) -> Double { chip.at?.timeIntervalSince1970 ?? 0 }
    // Stable by hand: a tie keeps the order the chips arrived in. Split into steps so each closure type-checks on its own.
    func newestFirst(_ chips: [ChipRecord]) -> [ChipRecord] {
        let numbered: [(offset: Int, chip: ChipRecord)] = chips.enumerated().map { (offset: $0.offset, chip: $0.element) }
        let sorted = numbered.sorted { (a: (offset: Int, chip: ChipRecord), b: (offset: Int, chip: ChipRecord)) -> Bool in
            let (ta, tb) = (time(a.chip), time(b.chip))
            if ta != tb { return ta > tb }
            return a.offset < b.offset
        }
        return sorted.map { $0.chip }
    }
    var ordered: [ChipGroup] = []
    for key in order {
        guard var group = groups[key] else { continue }
        group.chips = newestFirst(group.chips)
        ordered.append(group)
    }
    let numberedGroups: [(offset: Int, group: ChipGroup)] = ordered.enumerated().map { (offset: $0.offset, group: $0.element) }
    let sortedGroups = numberedGroups.sorted { (a: (offset: Int, group: ChipGroup), b: (offset: Int, group: ChipGroup)) -> Bool in
        let ta = a.group.chips.first.map(time) ?? 0
        let tb = b.group.chips.first.map(time) ?? 0
        if ta != tb { return ta > tb }
        return a.offset < b.offset
    }
    return sortedGroups.map { $0.group }
}

/// How long ago a chip was made, in a few words: "just now", "12 min ago", "5 h ago", "55 days ago" and then months. A chip with no time says nothing.
public func chipAgeWords(_ at: Date?, now: Date = Date()) -> String {
    guard let at else { return "" }
    let minutes = max(0, Int(floor(now.timeIntervalSince(at) / 60)))
    if minutes < 1 { return "just now" }
    if minutes < 60 { return "\(minutes) min ago" }
    if minutes < 1440 { return "\(minutes / 60) h ago" }
    let days = minutes / 1440
    if days < 100 { return days == 1 ? "1 day ago" : "\(days) days ago" }
    return "\(days / 30) months ago"
}

public func chipCountWords(_ n: Int) -> String { n == 1 ? "1 chip waiting" : "\(n) chips waiting" }

/// The server words where a chip opens from the chat it was made in, as "this session". On the Chips page that chat is the group's heading, so it is "its chat".
public func chipOpensWords(_ text: String?) -> String {
    (text ?? "").replacingOccurrences(of: #"\bthis session\b"#, with: "its chat", options: .regularExpression)
}
