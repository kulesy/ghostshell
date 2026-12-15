import GhostShellKit
import SwiftUI

/// Starts the sidebar's keys on a Mac, where the page's own key handler has no equivalent. A phone has no keyboard keys to bind.
struct SidebarKeysHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(SidebarState.self) private var state
    let organise: OrganiseModel
    #if os(macOS)
    @State private var keys = SidebarKeys()
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onAppear { keys.install(model, state, organise) }
            .onDisappear { keys.remove() }
        #else
        content
        #endif
    }
}

#if os(macOS)
import AppKit

/// The keys the page's list answers that a native list does not: Cmd+A to archive, Esc to end a pick, Left and Right to fold, and the arrows that keep walking
/// while the prompt box holds the focus after a keyboard move. See `public/ui/sessions-list.js` and `public/ui/walk-focus.js`.
@MainActor
final class SidebarKeys {
    private var monitor: Any?
    private weak var app: AppModel?
    private weak var state: SidebarState?
    private weak var organise: OrganiseModel?
    /// The pick Shift+Arrow grows from the walked row, and the row the walk has reached while it grows.
    private var pick = PickState.none
    private var cursor: String?

    func install(_ app: AppModel, _ state: SidebarState, _ organise: OrganiseModel) {
        (self.app, self.state, self.organise) = (app, state, organise)
        guard monitor == nil else { return }
        // NOTE: [15 Dec 2026] EK - A local monitor sees a key before the window's key equivalents, so Cmd+A can archive here and otherwise pass on to Select All.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                return self.handle(event)
            }
        }
    }

    func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    // MARK: Reading the event

    static func mods(of event: NSEvent) -> WalkRules.Mods {
        let flags = event.modifierFlags
        var mods: WalkRules.Mods = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.shift) { mods.insert(.shift) }
        return mods
    }

    static func key(of event: NSEvent) -> WalkRules.Key {
        switch event.keyCode {
        case 126: .up
        case 125: .down
        case 123: .left
        case 124: .right
        case 115: .home
        case 119: .end
        case 36, 76: .enter
        default: event.charactersIgnoringModifiers?.lowercased() == "a" ? .a : .other
        }
    }

    /// Where the focus is. Only the sidebar's own table counts as the list, so a table anywhere else keeps Select All.
    static func focus(of responder: NSResponder?, list: NSView?) -> WalkRules.Focus {
        if responder is NSText { return .field }
        guard let table = responder as? NSTableView, let list, table.window != nil, table.window === list.window else { return .other }
        let area = list.convert(list.bounds, to: nil)
        let shown = (table.enclosingScrollView ?? table).convert((table.enclosingScrollView ?? table).bounds, to: nil)
        return area.contains(CGPoint(x: shown.midX, y: shown.midY)) ? .list : .other
    }

    // MARK: The monitor

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let app, let state, let organise, app.phase == .signedIn, let window = event.window, window === state.listView?.window, window.attachedSheet == nil else { return event }
        if event.type == .leftMouseDown { state.walking = false; return event }
        if !state.picking { pick = .none; cursor = nil }
        let key = Self.key(of: event), mods = Self.mods(of: event)
        let responder = window.firstResponder
        let focus = Self.focus(of: responder, list: state.listView)
        let box = responder as? ComposerNSTextView
        // The slash list and an input method keep their own keys, as the page's prompt box does.
        let carrying = state.walking && box.map { !$0.hasMarkedText() && !$0.string.hasPrefix("/") } == true

        if key == .a, mods == .command { return commandA(event, focus: focus, walking: carrying) }
        if event.keyCode == 53, mods.isEmpty, state.picking, focus == .list {
            organise.clearSelection()
            return nil
        }
        // With rows picked the plain arrows are left to the box, since a Mac list draws no focus ring for them to move.
        let moves = [WalkRules.Key.up, .down, .home, .end].contains(key)
        if carrying, WalkRules.isWalkKey(key, mods, composing: false), !(state.picking && mods.isEmpty && moves) {
            walk(key, mods)
            return nil
        }
        if focus == .list, mods.isEmpty, key == .left || key == .right, fold(opening: key == .right) { return nil }
        state.walking = false
        return event
    }

    // MARK: Cmd+A

    /// Archives, or lets the key through to Select All. The list and a prompt box right after a walk archive. Any other focus, or one that cannot be told, selects all.
    private func commandA(_ event: NSEvent, focus: WalkRules.Focus, walking: Bool) -> NSEvent? {
        guard let app, let state, let organise else { return event }
        guard WalkRules.archivesOnCmdA(focus, walking: walking) else {
            state.walking = false
            return event
        }
        let index = organise.index
        let modal = organise.asking != nil || organise.naming?.inline == false
        let picked = state.picking ? organise.ordered(state.selection) : []
        let facts = WalkRules.Facts(modal: modal, form: organise.naming?.inline == true, current: app.navigator.selectedSessionID, picked: picked, listed: { OrganiseRules.find(index, $0) != nil })
        switch WalkRules.archiveTarget(facts) {
        case .leave:
            // A list has no text to select, and Select All there would pick every session for the next Cmd+A to archive.
            return focus == .list ? nil : event
        case .take:
            return nil
        case .one(let id):
            if !event.isARepeat, let row = OrganiseRules.find(index, id) { organise.archive(row, asksFirst: true) }
            return nil
        case .many(let ids):
            if !event.isARepeat { organise.archiveMany(ids) }
            return nil
        }
    }

    // MARK: Walking

    private func walk(_ key: WalkRules.Key, _ mods: WalkRules.Mods) {
        guard let app, let state, let organise else { return }
        let order = organise.drawn().flatMap(\.rows)
        let open = app.navigator.selectedSessionID
        switch key {
        case .up, .down:
            if mods.contains(.shift) { extendPick(order, from: open, down: key == .down) } else if let to = WalkRules.flip(order, from: open, down: key == .down) { app.navigator.openSession(to) }
        case .home, .end:
            if let to = key == .home ? order.first : order.last, to != open { app.navigator.openSession(to) }
        case .left, .right:
            _ = fold(opening: key == .right)
        default:
            break
        }
        state.walking = true
    }

    private func extendPick(_ order: [String], from open: String?, down: Bool) {
        guard let state else { return }
        let now: Set<String> = state.picking ? state.selection : []
        if Set(pick.ids) != now {
            let ids = order.filter(now.contains)
            pick = PickState(ids: ids, base: ids)
            cursor = nil
        }
        guard let from = cursor ?? open, let go = PickRules.step(pick, order, from: from, down: down) else { return }
        pick = go.state
        cursor = go.to
        state.setSelection(Set(pick.ids), picking: true)
    }

    /// Left and Right on the open row, as on the page: its family folds or unfolds, and otherwise the key goes to the row it is nested under or its first nested row.
    private func fold(opening: Bool) -> Bool {
        guard let app, let state, let organise, !state.picking, let id = app.navigator.selectedSessionID, let row = OrganiseRules.find(organise.index, id) else { return false }
        let move = WalkRules.foldMove(opening: opening, hasKids: !row.children.isEmpty, unfolded: state.isUnfolded(row.id), owner: row.parent, firstChild: row.children.first?.id)
        switch move {
        case .fold: state.setUnfolded(row.id, false)
        case .unfold: state.setUnfolded(row.id, true)
        case .goTo(let to): app.navigator.openSession(to)
        case nil: return false
        }
        return true
    }
}

/// What the menu keys do. Each reads the app's own models, so the key works from any window state the page's does.
@MainActor
enum SidebarActions {
    /// Alt+Down and Alt+Up: opens the session below or above in the list, or the first when none is open. A dialog or a name box is left alone.
    static func flip(_ app: AppModel, down: Bool) {
        guard let organise = app.organise, let state = organise.state, NSApp.keyWindow?.attachedSheet == nil, organise.asking == nil, organise.naming == nil else { return }
        let order = organise.drawn().flatMap(\.rows)
        guard let to = WalkRules.flip(order, from: app.navigator.selectedSessionID, down: down) else { return }
        state.walking = true
        app.navigator.openSession(to)
    }

    /// Ctrl+` shows or hides the open chat's terminal, where it has one.
    static func toggleTerminal(_ app: AppModel) {
        guard let chat = app.openChat, chat.terminalAvailable else { return }
        chat.terminalOpen.toggle()
    }

    /// Cmd+' adds the selected transcript text to the prompt box as a quote. Nothing selected there leaves it alone.
    static func quote(_ app: AppModel) {
        guard let chat = app.openChat, let text = selectedText(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        ComposerStore.shared.addQuote(text, fromID: chat.sessionID, fromTitle: chat.session.title)
        ComposerModel.of(chat) { [app] in await app.refreshIndex() }.requestFocus()
    }

    /// The text selected in the transcript, never what is typed in a box. A selection SwiftUI draws is read by asking the responder chain to copy, and the clipboard is put back.
    private static func selectedText() -> String? {
        let responder = NSApp.keyWindow?.firstResponder
        if let view = responder as? NSTextView {
            guard !view.isEditable, view.selectedRange().length > 0 else { return nil }
            return (view.string as NSString).substring(with: view.selectedRange())
        }
        if responder is NSText { return nil }
        let board = NSPasteboard.general
        let kept = board.pasteboardItems?.map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } } ?? []
        let before = board.changeCount
        let handled = NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        guard handled, board.changeCount != before else { return nil }
        let text = board.string(forType: .string)
        board.clearContents()
        _ = board.writeObjects(kept.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        })
        return text
    }
}

/// The menu bar's keys for the sidebar and the open chat: Alt+Down and Alt+Up to flip sessions, Ctrl+` for the terminal and Cmd+' to quote.
public struct SidebarCommands: Commands {
    let model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Next Session") { SidebarActions.flip(model, down: true) }
                .keyboardShortcut(.downArrow, modifiers: .option)
                .disabled(model.phase != .signedIn)
            Button("Previous Session") { SidebarActions.flip(model, down: false) }
                .keyboardShortcut(.upArrow, modifiers: .option)
                .disabled(model.phase != .signedIn)
            Button("Terminal") { SidebarActions.toggleTerminal(model) }
                .keyboardShortcut("`", modifiers: .control)
                .disabled(model.phase != .signedIn)
            Button("Quote Selection") { SidebarActions.quote(model) }
                .keyboardShortcut("'", modifiers: .command)
                .disabled(model.phase != .signedIn)
        }
    }
}
#endif
