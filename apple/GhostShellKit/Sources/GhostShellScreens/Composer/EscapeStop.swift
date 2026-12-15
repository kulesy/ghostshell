#if os(macOS)
import AppKit
import GhostShellKit
import SwiftUI

/// Escape stops a busy chat from anywhere in its window, as the page's document listener does. The text box's own Escape (`ComposerModel.escape`) covers the box. This
/// covers the rest of the window, where no view of ours is listening, so it reads the key before the window dispatches it and leaves the key alone wherever
/// something nearer would use it.
struct EscapeStop: NSViewRepresentable {
    let model: ComposerModel
    let viewer: @MainActor () -> Bool

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) { (view.model, view.viewerOpen) = (model, viewer) }
    static func dismantleNSView(_ view: Listener, coordinator: ()) { view.stopListening() }

    @MainActor
    final class Listener: NSView {
        var model: ComposerModel?
        var viewerOpen: @MainActor () -> Bool = { false }
        private var monitor: Any?
        private var menus: [Any] = []
        private var tracking = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopListening()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.stops(on: event) ?? false } ? nil : event
            }
            // A native menu, such as the model menu, takes the key to close itself.
            let center = NotificationCenter.default
            menus = [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)].map { name, begins in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tracking = begins } }
            }
        }

        func stopListening() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            menus.forEach(NotificationCenter.default.removeObserver)
            (monitor, menus, tracking) = (nil, [], false)
        }

        /// Whether something nearer the key uses it. A sheet, popover or panel is a window of its own, so a key sent to one never reaches here. What is left is the
        /// text a person is typing in, which may be composing, and a widget's page, which has its own use for the key.
        private func used(in window: NSWindow) -> Bool {
            if tracking || window.attachedSheet != nil || viewerOpen() { return true }
            let responder = window.firstResponder
            if responder is NSText || responder is NSTextInputClient { return true }
            var view = responder as? NSView
            while let current = view {
                if current is WidgetWebView { return true }
                view = current.superview
            }
            return false
        }

        /// True when the key stopped the chat, so it is not passed on.
        private func stops(on event: NSEvent) -> Bool {
            guard event.keyCode == 53, let window, event.window === window, let model else { return false }
            // With the text box focused, `used` is true and `ComposerModel.escape` orders command mode, then the slash list, then stop.
            let composing = (window.firstResponder as? NSTextInputClient)?.hasMarkedText() ?? false
            guard EscapeRules.stops(draft: model.chat == nil, busy: model.busy, composing: composing, used: used(in: window)) else { return false }
            Task { await model.stop() }
            return true
        }
    }
}
#endif
