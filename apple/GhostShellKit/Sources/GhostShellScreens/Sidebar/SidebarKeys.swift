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
import WebKit

/// The keys the page's list answers that a native list does not: Cmd+A to archive, Esc to end a pick, the arrows, Home, End and Enter on a focus ring that moves apart
/// from the open chat, Shift+Arrow to pick, and Cmd and Shift clicks. The arrows also keep walking while the prompt box holds the focus after a keyboard move.
/// See `public/ui/sessions-list.js` and `public/ui/walk-focus.js`.
@MainActor
final class SidebarKeys {
    private var monitor: Any?
    private weak var app: AppModel?
    private weak var state: SidebarState?
    private weak var organise: OrganiseModel?
    func install(_ app: AppModel, _ state: SidebarState, _ organise: OrganiseModel) {
        (self.app, self.state, self.organise) = (app, state, organise)
        guard monitor == nil else { return }
        // NOTE: [15 Dec 2026] EK - A local monitor sees a key before the window's key equivalents, so Cmd+A can archive here and otherwise pass on to Select All.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            // NSEvent is not Sendable, so only a Bool leaves the main actor.
            let passes = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return true }
                return self.handle(event) != nil
            }
            return passes ? event : nil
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

    /// Where the focus is. Text, a text input client and a web view (which holds the terminal's and any widget's fields) keep Select All, and so does a focus that cannot
    /// be told. Anything else in the main window, such as a button, the window itself or the transcript, is outside text, where the page archives.
    static func focus(of responder: NSResponder?, in window: NSWindow, list: NSView?) -> WalkRules.Focus {
        guard let responder, window.isMainWindow || window.isKeyWindow else { return .away }
        if responder is NSText || responder is NSTextInputClient { return .field }
        var view = responder as? NSView
        while let found = view {
            if found is WKWebView { return .field }
            view = found.superview
        }
        if let table = responder as? NSTableView, table === Self.table(near: list) { return .list }
        return .outside
    }

    /// The sidebar's own table: the one whose scroll view sits where the list's probe view is, so a table anywhere else is never taken for it.
    static func table(near list: NSView?) -> NSTableView? {
        guard let list, let root = list.window?.contentView else { return nil }
        let area = list.convert(list.bounds, to: nil)
        func find(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView {
                let frame: NSView = table.enclosingScrollView ?? table
                let shown = frame.convert(frame.bounds, to: nil)
                if area.contains(CGPoint(x: shown.midX, y: shown.midY)) { return table }
            }
            for sub in view.subviews { if let hit = find(sub) { return hit } }
            return nil
        }
        return find(root)
    }

    /// Select All sent down the responder chain, and the key taken, so a hint key on a row's own menu never sees a Cmd+A.
    private static func selectAll() -> NSEvent? {
        NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
        return nil
    }

    // MARK: The monitor

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let app, let state, let organise else { return event }
        let isKey = event.type == .keyDown
        let key = isKey ? Self.key(of: event) : .other
        let mods = Self.mods(of: event)
        // NOTE: [15 Dec 2026] EK - Every plain Cmd+A is taken here, even from a window or state this list does not act in. The Archive item on a row's own menu carries the same key, and AppKit may run it before Select All.
        let selectsAll = isKey && key == .a && mods == .command
        guard app.phase == .signedIn, let window = event.window, window === state.listView?.window, window.attachedSheet == nil else {
            return selectsAll ? Self.selectAll() : event
        }
        if event.type == .leftMouseDown { return mouseDown(event, in: window) }
        guard isKey else { return event }
        let responder = window.firstResponder
        let focus = Self.focus(of: responder, in: window, list: state.listView)
        let box = responder as? ComposerNSTextView
        // The slash list and an input method keep their own keys, as the page's prompt box does.
        let carrying = state.walking && box.map { !$0.hasMarkedText() && !$0.string.hasPrefix("/") } == true

        // The keys know the outline's rows and not the search hits, so a search keeps the list's own keys. A search never archives, as on the page.
        if state.searching { return selectsAll ? (focus == .list ? nil : Self.selectAll()) : event }
        if selectsAll { return commandA(event, focus: focus, walking: carrying) }
        if event.keyCode == 53, mods.isEmpty, state.picking, focus == .list {
            organise.clearSelection()
            return nil
        }
        if carrying, WalkRules.isWalkKey(key, mods, composing: false) { return move(key, mods, in: window, fromBox: true) ? nil : event }
        if focus == .list, mods.isEmpty || mods == .shift {
            if move(key, mods, in: window, fromBox: false) { return nil }
            // A key with nowhere to go leaves the ring where it is, and the list's own arrows would move from the open row instead.
            if key != .enter, WalkRules.isWalkKey(key, mods, composing: false) { return nil }
        }
        state.walking = false
        // Typing takes the ring away, as it does the page's `:focus-visible`.
        state.clearRing()
        return event
    }

    /// A click clears the ring and the walk. Cmd or Shift on a session row picks it as the page's `clickRow` does, over the rows as drawn, and the click goes no further,
    /// so the list's own anchor never takes part. The row is the one under the pointer. A click on a button inside it is the button's.
    private func mouseDown(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard let app, let state, let organise else { return event }
        state.walking = false
        state.clearRing()
        let mods = Self.mods(of: event)
        guard !state.searching, mods == .command || mods == .shift, let id = state.hovered, let list = state.listView,
              list.convert(list.bounds, to: nil).contains(event.locationInWindow), !Self.onControl(event, in: window) else { return event }
        let order = organise.drawn().flatMap(\.rows)
        guard order.contains(id) else { return event }
        let now = state.pickNow(order)
        state.apply(mods == .command ? PickRules.toggle(now, id) : PickRules.extend(now, order, id), open: app.navigator.selectedSessionID)
        state.walkFrom = WalkStop.key(.session, id)
        if let table = Self.table(near: list) { window.makeFirstResponder(table) }
        return nil
    }

    /// Whether the pointer is on a button, a menu button or a fold, which the click belongs to.
    private static func onControl(_ event: NSEvent, in window: NSWindow) -> Bool {
        let screen = window.convertPoint(toScreen: event.locationInWindow)
        guard let hit = window.contentView?.accessibilityHitTest(screen) as? NSAccessibilityProtocol, let role = hit.accessibilityRole() else { return false }
        return [NSAccessibility.Role.button, .menuButton, .popUpButton, .checkBox, .disclosureTriangle].contains(role)
    }

    // MARK: Cmd+A

    /// Archives as the page does, or sends the key on to Select All. The key is taken either way. The list, any other view of the main window outside text, and a prompt box
    /// right after a walk archive. A text field, or a focus that cannot be told, selects all.
    private func commandA(_ event: NSEvent, focus: WalkRules.Focus, walking: Bool) -> NSEvent? {
        guard let app, let state, let organise else { return Self.selectAll() }
        guard WalkRules.archivesOnCmdA(focus, walking: walking) else {
            state.walking = false
            return Self.selectAll()
        }
        let index = organise.index
        let modal = organise.asking != nil || organise.naming?.inline == false
        let picked = state.picking ? organise.ordered(state.selection) : []
        // Only a ring the list holds counts, as the page's `:focus-visible` row does.
        let prefix = WalkStop.key(.session, "")
        let ring = focus == .list ? state.ring : nil
        let ringedID = ring.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }
        let facts = WalkRules.Facts(modal: modal, form: organise.naming?.inline == true, ringed: ringedID, ringedOther: ring != nil && ringedID == nil,
                                    current: app.navigator.selectedSessionID, picked: picked, listed: { OrganiseRules.find(index, $0) != nil })
        switch WalkRules.archiveTarget(facts) {
        case .leave:
            // A list has no text to select, and Select All there would pick every session for the next Cmd+A to archive.
            return focus == .list ? nil : Self.selectAll()
        case .take:
            return nil
        case .one(let id):
            if !event.isARepeat, let row = OrganiseRules.find(index, id) { state.clearRing(); organise.archive(row, asksFirst: true) }
            return nil
        case .many(let ids):
            if !event.isARepeat { state.clearRing(); organise.archiveMany(ids) }
            return nil
        }
    }

    // MARK: Walking

    /// One key of the walk, from the focus ring or else the open row, as the page's `walk`. Returns whether the key was used, and a key from the prompt box always is.
    private func move(_ key: WalkRules.Key, _ mods: WalkRules.Mods, in window: NSWindow, fromBox: Bool) -> Bool {
        guard let app, let state, let organise else { return false }
        let (stops, headings) = organise.stops()
        let open = app.navigator.selectedSessionID
        let openAt = open.flatMap { id in stops.firstIndex { $0.key == WalkStop.key(.session, id) } }
        let at = (state.ring ?? state.walkFrom).flatMap { ring in stops.firstIndex { $0.key == ring } } ?? openAt

        if mods == .shift {
            // Shift+Arrow grows the pick from the row the walk is on, and the focus follows it.
            let order = organise.drawn().flatMap(\.rows)
            guard key == .up || key == .down, let at, stops[at].kind == .session,
                  let go = PickRules.step(state.pickNow(order), order, from: stops[at].id, down: key == .down) else { return fromBox }
            state.apply(go.state, open: open)
            land(WalkStop.key(.session, go.to), in: window)
            return true
        }
        guard mods.isEmpty else { return fromBox }
        switch key {
        case .up, .down, .home, .end:
            guard let to = WalkRules.landing(count: stops.count, at: at, key: key, start: openAt ?? 0) else { return fromBox }
            let stop = stops[to]
            // Up and Down open the session they land on unless rows are picked, and then the prompt box takes the focus. Headings, Home and End only move the ring.
            if key == .up || key == .down, stop.kind == .session, !state.picking, stop.id != open {
                state.clearRing()
                state.walking = true
                app.navigator.openSession(stop.id)
            } else {
                land(stop.key, in: window)
            }
            return true
        case .left, .right:
            guard let at, let side = WalkRules.sideMove(stops[at], opening: key == .right) else { return fromBox }
            switch side {
            case .toggle: toggle(stops[at])
            case .goTo(let to): land(to, in: window)
            }
            return true
        case .enter:
            guard !fromBox else { return true }
            guard let ring = state.ring, let stop = stops.first(where: { $0.key == ring }) else { return false }
            switch stop.kind {
            case .session:
                app.navigator.openSession(stop.id)
            case .heading:
                guard let heading = headings[stop.key] else { return false }
                if hasChat(heading, app, state) { openGroupChat(heading, in: app) } else { state.setOpen(heading.id, !state.isOpen(heading.id)) }
            case .idle, .scheduled:
                return false
            }
            return true
        default:
            return fromBox
        }
    }

    /// The fold a Left or Right flips, whose own chevron does the same: a heading's section, a routine's earlier runs or a family.
    private func toggle(_ stop: WalkStop) {
        guard let state, let open = stop.fold else { return }
        switch stop.kind {
        case .heading:
            state.setOpen(stop.id, !open)
        case .session:
            if let routine = stop.earlier {
                if open { state.openEarlier.remove(routine) } else { state.openEarlier.insert(routine) }
            } else {
                state.setUnfolded(stop.id, !open)
            }
        case .idle, .scheduled:
            break
        }
    }

    /// Puts the ring on a stop and the focus in the sidebar's table, so the keys carry on from there and the prompt box lets go of them.
    private func land(_ key: String, in window: NSWindow) {
        guard let state else { return }
        state.ring = key
        state.walking = false
        if let table = Self.table(near: state.listView) { window.makeFirstResponder(table) }
    }
}

/// What the menu keys do. Each reads the app's own models, so the key works from any window state the page's does.
@MainActor
enum SidebarActions {
    /// Alt+Down and Alt+Up: opens the session below or above in the list, or the first when none is open. A dialog or a name box is left alone.
    static func flip(_ app: AppModel, down: Bool) {
        guard let organise = app.organise, let state = organise.state, NSApp.keyWindow?.attachedSheet == nil, organise.asking == nil, organise.naming == nil, !state.searching else { return }
        let order = organise.drawn().flatMap(\.rows)
        guard let to = WalkRules.flip(order, from: app.navigator.selectedSessionID, down: down) else { return }
        state.walking = true
        state.clearRing()
        app.navigator.openSession(to)
    }

    /// Ctrl+` shows or hides the open chat's terminal, where it has one.
    static func toggleTerminal(_ app: AppModel) {
        guard let chat = app.openChat, chat.terminalAvailable else { return }
        chat.terminalOpen.toggle()
    }
}

/// The menu bar's keys for the sidebar and the open chat: Alt+Down and Alt+Up to flip sessions, and Ctrl+` for the terminal.
public struct SidebarKeyCommands: Commands {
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
        }
    }
}
#endif
