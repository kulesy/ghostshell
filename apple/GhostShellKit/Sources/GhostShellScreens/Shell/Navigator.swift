import GhostShellKit
import SwiftUI

/// The keys a layer over the window listens for. The window hands them over in one place, and each layer says what they do.
public enum LayerKey: Sendable { case escape, left, right, up, down, pageUp, pageDown, home, end, tab, backTab, activate }

/// Holds what the detail pane shows. A screen puts itself there with `navigator.show { MyScreen() }`, so adding a screen
/// never edits a central list of destinations.
@Observable @MainActor
public final class Navigator {
    public private(set) var detail: AnyView?
    public private(set) var selectedSessionID: String?
    /// Which sidebar entry the screen belongs to ("routines", "scheduled", or a form's name from `routinePage` and `scheduledPage`), so the sidebar marks it as the page does. Nil for the rest.
    public private(set) var page: String?
    /// Where the New session screen on show started, so New session on that screen follows the page's rule. Nil on every other screen.
    public private(set) var newSession: NewSessionStart?
    /// A layer over the whole window that the image viewer, the force-restart question and the Mac's search use. Each draws and removes only its own, through `raise` and `lower`.
    public private(set) var overlay: AnyView?
    /// Whether the layer blurs the window behind it, as the page's viewer does.
    public private(set) var overlayBlur = false
    /// What the layer does with a key. It is read when a key arrives, so it is not observed.
    @ObservationIgnored public private(set) var overlayKeys: ((LayerKey) -> Bool)?
    /// The session whose box takes the focus as it opens, because the page hands the focus on from the box that started it, or from search (composer.js:187,192).
    public private(set) var focusOnOpen: String?
    private var overlayOwner: String?

    public init() {}

    /// Any screen shown here clears the chosen row, so choosing the same session again opens it.
    public func show<Content: View>(page: String? = nil, @ViewBuilder _ content: () -> Content) {
        detail = AnyView(content())
        selectedSessionID = nil
        newSession = nil
        self.page = page
    }

    /// Shows the New session screen for a place to start in.
    public func startSession(_ start: NewSessionStart) {
        show { NewSessionScreen(group: start.group, parent: start.parent, beside: start.beside) }
        newSession = start
    }

    /// Shows a session's chat and marks its row as chosen.
    public func openSession(_ id: String, focusingComposer: Bool = false) {
        guard id != selectedSessionID else { return }
        focusOnOpen = focusingComposer ? id : nil
        show { ChatScreen(sessionID: id) }
        selectedSessionID = id
    }

    /// Whether the search dialog is open. A phone draws it over the sidebar, and the Mac as the window's layer.
    public var searching: Bool { overlayOwner == "search" }

    /// Nothing opens over another layer, because the page's viewer and force-restart question both swallow the find key (viewer.js:92).
    public func openSearch() {
        guard overlayOwner == nil else { return }
        // Esc closes it wherever the focus is in the dialog, as on the page (dialog.js:78).
        raise("search", keys: { [weak self] key in
            guard key == .escape else { return false }
            self?.closeSearch()
            return true
        }, AnyView(SearchDialog()))
    }

    public func closeSearch() { lower("search") }

    public func toggleSearch() {
        if searching { closeSearch() } else { openSearch() }
    }

    /// The owner hands over `keys` here and nowhere else, because a resize can lower and raise the layer in one update, and its views then never appear again.
    public func raise(_ owner: String, blur: Bool = false, keys: ((LayerKey) -> Bool)? = nil, _ layer: AnyView) {
        overlay = layer
        overlayBlur = blur
        overlayKeys = keys
        overlayOwner = owner
    }

    /// Takes the layer down only if `owner` put it up, so a chat leaving the screen cannot remove another screen's dialog.
    public func lower(_ owner: String) {
        guard overlayOwner == owner else { return }
        overlay = nil
        overlayKeys = nil
        overlayOwner = nil
    }

    /// Back to the empty pane.
    public func clear() {
        overlay = nil
        overlayKeys = nil
        overlayOwner = nil
        detail = nil
        selectedSessionID = nil
        newSession = nil
        page = nil
    }
}
