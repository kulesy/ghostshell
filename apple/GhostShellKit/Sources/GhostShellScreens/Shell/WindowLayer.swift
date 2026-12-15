#if os(macOS)
import AppKit
import SwiftUI

/// A view drawn over the whole window, above its content and the sidebar's list, while `isUp`. It is in the window only then, so it never takes a click
/// otherwise. When it goes, focus returns to what had it.
struct WindowLayer<Content: View>: NSViewRepresentable {
    let isUp: Bool
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ anchor: Anchor, context: Context) {
        anchor.shown = isUp ? AnyView(content) : nil
        anchor.sync()
    }

    final class Anchor: NSView {
        var shown: AnyView?
        private var host: NSHostingView<AnyView>?
        private var before: NSResponder?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            sync()
        }

        func sync() {
            guard let window, let root = window.contentView else { return }
            if let shown {
                if let host { host.rootView = shown; return }
                let fresh = NSHostingView(rootView: shown)
                // The test run's self-render finds it by this, because the window's own picture leaves it out.
                fresh.identifier = NSUserInterfaceItemIdentifier("window-layer")
                fresh.sceneBridgingOptions = []
                fresh.frame = root.bounds
                fresh.autoresizingMask = [.width, .height]
                root.addSubview(fresh)
                before = window.firstResponder
                window.makeFirstResponder(fresh)
                host = fresh
            } else if let host {
                host.removeFromSuperview()
                self.host = nil
                if let before, before !== window, (before as? NSView)?.window === window { window.makeFirstResponder(before) } else { window.makeFirstResponder(root) }
                before = nil
            }
        }
    }
}
#endif
