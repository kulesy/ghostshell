import Foundation

/// A tab of the chat's side panel, in the order the page lists them (`TAB_LABEL` in public/ui/terminal-rules.js). Subagents is the next PBI's, and has no screen yet.
public enum PanelKind: String, Codable, CaseIterable, Sendable {
    case subs, agents, terminal, file

    public var label: String {
        switch self {
        case .subs: "Sub sessions"
        case .agents: "Subagents"
        case .terminal: "Terminal"
        case .file: "File"
        }
    }
}

/// Whether the panel sits beside the chat or covers it.
public enum PanelMode: Sendable { case over, side }

/// The keys the resize handle and the tab row take.
public enum PanelKey: Sendable { case left, right, home, end }

/// The rules of the chat's side panel, as `public/ui/terminal-rules.js` has them, so the page and the app lay it out the same way.
public enum PanelRules {
    /// Points. The panel is at least `min` wide and leaves the chat at least `chatMin`, and a pane narrower than `overBelow` has no room for both.
    public static let min = 288.0
    public static let fallback = 448.0
    public static let chatMin = 320.0
    public static let overBelow = 704.0
    public static let step = 16.0
    public static let bigStep = 64.0

    public static func mode(_ paneWidth: Double) -> PanelMode { paneWidth < overBelow ? .over : .side }

    /// The widest the panel can be in a pane `paneWidth` wide.
    public static func widest(_ paneWidth: Double) -> Double { Swift.max(min, paneWidth - chatMin) }

    /// A wanted width held between the least and the most, and the default for none.
    public static func clamp(_ want: Double?, _ paneWidth: Double) -> Double {
        let wanted = want.flatMap { $0.isFinite && $0 != 0 ? $0 : nil } ?? fallback
        return Swift.min(Swift.max(wanted, min), widest(paneWidth)).rounded()
    }

    /// The width a key gives the resize handle. The panel is on the right, so the left arrow makes it wider, and Shift takes a bigger step.
    public static func widthByKey(_ key: PanelKey, shift: Bool, width: Double, paneWidth: Double) -> Double {
        let size = shift ? bigStep : step
        switch key {
        case .left: return clamp(width + size, paneWidth)
        case .right: return clamp(width - size, paneWidth)
        case .home: return clamp(min, paneWidth)
        case .end: return clamp(widest(paneWidth), paneWidth)
        }
    }

    /// The tabs a panel offers, Sub sessions first: it when the chat has sub sessions, Subagents when it has had helpers, the terminal when the server has one, and the file while one is open.
    public static func tabs(subs: Bool = false, agents: Bool = false, terminal: Bool = false, file: Bool = false) -> [PanelKind] {
        [subs ? PanelKind.subs : nil, agents ? .agents : nil, terminal ? .terminal : nil, file ? .file : nil].compactMap { $0 }
    }

    /// What names the panel to a screen reader: the tabs it holds, as "Sub sessions, terminal and file".
    public static func name(_ tabs: [PanelKind]) -> String {
        let names = tabs.enumerated().map { $0.offset == 0 ? $0.element.label : $0.element.label.lowercased() }
        guard names.count > 1 else { return names.first ?? "" }
        return "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1])"
    }

    public enum Press: Sendable { case show, close }

    /// What a header button for `tab` does: it closes the panel when that tab is on show, and otherwise opens the panel on it. `shown` is nil while the panel is closed.
    public static func press(shown: PanelKind?, _ tab: PanelKind) -> Press { shown == tab ? .close : .show }

    /// Whether a chat's panel opens by itself on the Sub sessions tab: the chat offers it, nothing is saved for the chat, and the pane has room beside the chat.
    public static func opensByDefault(saved: Bool, offered: Bool, mode: PanelMode) -> Bool { offered && !saved && mode == .side }

    /// The tab on show: the one asked for if the panel offers it, else the first it does, else none.
    public static func shown(_ tab: PanelKind, in tabs: [PanelKind]) -> PanelKind? { tabs.contains(tab) ? tab : tabs.first }

    /// Where the panel goes when the file is closed: the first of the terminal, Sub sessions and Subagents the chat offers, and none when the panel closes.
    public static func backFromFile(in tabs: [PanelKind]) -> PanelKind? { [PanelKind.terminal, .subs, .agents].first { tabs.contains($0) } }

    /// The tab a key moves to: the arrows wrap, Home and End go to the ends, and a tab the panel does not hold has none.
    public static func tab(byKey key: PanelKey, from tab: PanelKind, in tabs: [PanelKind]) -> PanelKind? {
        guard let at = tabs.firstIndex(of: tab) else { return nil }
        let next: Int
        switch key {
        case .right: next = at + 1
        case .left: next = at - 1
        case .home: next = 0
        case .end: next = tabs.count - 1
        }
        return tabs[(next + tabs.count) % tabs.count]
    }
}
