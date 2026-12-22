import GhostShellKit
import Observation
import SwiftUI

/// Which side panel each chat has open and on which tab, and how wide the panels are, as `public/ui/panel-state.js` keeps them. The open state and tab are kept for
/// the 100 newest chats, and the width is one for all of them. A panel that opened by itself is the app's choice and not the owner's, so it is held in memory only
/// and goes when the chat has no room for it. The state lives with `AppModel`, because a `ChatContext` lasts one visit.
@Observable @MainActor
final class PanelState {
    struct Choice: Codable, Equatable {
        var open: Bool
        var tab: PanelKind
    }

    private struct Entry: Codable {
        var id: String
        var choice: Choice
    }

    /// What a chat with nothing saved shows: closed, and the terminal when it is opened.
    static let closed = Choice(open: false, tab: .terminal)
    static let kept = 100

    /// The panel's width in points, as the owner last dragged it. The pane clamps it, so a window too narrow for it shows a narrower panel.
    private(set) var width = PanelRules.fallback

    /// The chat whose panel a button or a shortcut opened, until the panel takes the keyboard. One that opened by itself leaves the cursor where it is.
    private(set) var want: String?

    private var entries: [Entry]
    private var auto: [String: PanelKind] = [:]
    @ObservationIgnored private let defaults: UserDefaults?
    private static let panelsKey = "panel.byId", widthKey = "panel.width"

    /// With no `defaults` nothing is kept past this object, which is what a chat built outside the app gets.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        // A tab this build does not know is dropped, as the page's `valid` does.
        let read = defaults?.data(forKey: Self.panelsKey).flatMap { try? JSONDecoder().decode([FailableEntry].self, from: $0) } ?? []
        entries = Array(read.compactMap(\.entry).suffix(Self.kept))
        let saved = defaults?.double(forKey: Self.widthKey) ?? 0
        if saved.isFinite, saved > 0 { width = saved }
    }

    private struct FailableEntry: Decodable {
        let entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// The chat's panel as it stands: what the owner saved, else the one that opened by itself, else closed.
    func choice(_ id: String) -> Choice {
        entries.last { $0.id == id }?.choice ?? auto[id].map { Choice(open: true, tab: $0) } ?? Self.closed
    }

    func isSaved(_ id: String) -> Bool { entries.contains { $0.id == id } }

    /// Opens the chat's panel on `tab`, and saves it as the owner's choice.
    func show(_ id: String, _ tab: PanelKind) {
        put(id, Choice(open: true, tab: tab))
        want = id
    }

    /// True once for each time the owner opened the chat's panel.
    func takeWant(_ id: String) -> Bool {
        guard want == id else { return false }
        want = nil
        return true
    }

    func hide(_ id: String) { put(id, Choice(open: false, tab: choice(id).tab)) }

    /// What a header button or the shortcut for `tab` does. `shown` is the tab on show, or nil while the panel is closed.
    func toggle(_ id: String, _ tab: PanelKind, shown: PanelKind?) {
        switch PanelRules.press(shown: shown, tab) {
        case .close: hide(id)
        case .show: show(id, tab)
        }
    }

    /// Opens the panel on `tab` and saves nothing, so a chat the owner has opened or closed is left as it is.
    func openQuietly(_ id: String, _ tab: PanelKind) {
        guard !isSaved(id), auto[id] != tab else { return }
        auto[id] = tab
    }

    /// Takes a panel that opened by itself back, as it must when the chat no longer has room for it beside the chat.
    func closeQuietly(_ id: String) { auto[id] = nil }

    /// A panel that opened by itself stays that way when the owner picks another tab.
    func select(_ id: String, _ tab: PanelKind) {
        if auto[id] != nil, !isSaved(id) { auto[id] = tab } else { put(id, Choice(open: choice(id).open, tab: tab)) }
    }

    /// The width follows a drag as it moves, and is kept once it lets go.
    func setWidth(_ next: Double, keep: Bool = true) {
        let rounded = next.rounded()
        if keep { defaults?.set(rounded, forKey: Self.widthKey) }
        if rounded != width { width = rounded }
    }

    private func put(_ id: String, _ choice: Choice) {
        entries.removeAll { $0.id == id }
        entries.append(Entry(id: id, choice: choice))
        entries = Array(entries.suffix(Self.kept))
        auto[id] = nil
        defaults?.set(try? JSONEncoder().encode(entries), forKey: Self.panelsKey)
    }
}
