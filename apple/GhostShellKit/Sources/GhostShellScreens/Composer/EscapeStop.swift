#if os(macOS)
import AppKit
import GhostShellKit
import SwiftUI

/// Escape stops a busy chat from anywhere in its window, as the page's document listener does. The text box's own Escape (`ComposerModel.escape`) covers the box.
/// This sits at the END of the window's responder chain, so it hears the key only once every nearer view has passed it on, as the page's listener does for a key
/// nobody called `preventDefault` on.
struct EscapeStop: NSViewRepresentable {
    let model: ComposerModel

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.end.model = model }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.end.unlink() }

    @MainActor
    final class Anchor: NSView {
        let end = End()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            end.unlink()
            if let window { end.link(after: window) }
        }
    }

    @MainActor
    final class End: NSResponder {
        var model: ComposerModel?
        private weak var window: NSWindow?
        /// The press that already stopped the chat. A text view turns Escape into `cancelOperation`, so one press can come by both doors.
        private var stoppedAt: TimeInterval?

        func link(after window: NSWindow) {
            self.window = window
            nextResponder = window.nextResponder
            window.nextResponder = self
        }

        /// A web view passes on a key its page did not use, but the page's own widget frame never hands its keys to the document, so the widget keeps the key.
        private var inWidget: Bool {
            var view = window?.firstResponder as? NSView
            while let current = view, !(current is WidgetWebView) { view = current.superview }
            return view != nil
        }

        /// Takes this out of the chain wherever it now sits, as another responder may have been put in front of it since.
        func unlink() {
            defer { (window, nextResponder) = (nil, nil) }
            var before: NSResponder? = window
            while let current = before, current.nextResponder !== self { before = current.nextResponder }
            before?.nextResponder = nextResponder
        }

        override func keyDown(with event: NSEvent) {
            guard event.keyCode == 53 else { return super.keyDown(with: event) }
            if !stop(at: event.timestamp) { (nextResponder as? End)?.keyDown(with: event) }
        }

        /// An Escape nobody used ends here in silence, as on the page. `super` would beep for the key, and it has no `cancelOperation` at all.
        override func cancelOperation(_ sender: Any?) {
            if !stop(at: NSApp.currentEvent?.timestamp) { (nextResponder as? End)?.cancelOperation(sender) }
        }

        /// The page's test: no draft, a busy chat. True when the key was used.
        private func stop(at time: TimeInterval?) -> Bool {
            guard let model, model.chat != nil, model.busy, !inWidget else { return false }
            if time == nil || time != stoppedAt { Task { await model.stop() } }
            stoppedAt = time
            return true
        }
    }
}
#endif
