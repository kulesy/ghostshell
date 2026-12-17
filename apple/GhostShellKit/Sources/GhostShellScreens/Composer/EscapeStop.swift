#if os(macOS)
import AppKit
import GhostShellKit
import SwiftUI

/// Escape stops a busy chat from anywhere in its window, as the page's document listener does. The text box's own Escape (`ComposerModel.escape`) covers the box.
/// The window answers the key, so every nearer view has passed on it first, as the page's listener only acts on a key nobody called `preventDefault` on.
struct EscapeStop: NSViewRepresentable {
    let model: ComposerModel

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.model = model }

    @MainActor
    final class Anchor: NSView {
        private static let all = NSHashTable<Anchor>.weakObjects()
        private static var answered: Set<ObjectIdentifier> = []
        var model: ComposerModel?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            Self.all.add(self)
            Self.answerEscape(in: type(of: window))
        }

        /// SwiftUI makes the window, so its class cannot be subclassed here. A responder placed after the window hears the key only once AppKit has beeped for it.
        private static func answerEscape(in windowClass: NSWindow.Type) {
            let escape = #selector(NSResponder.cancelOperation(_:))
            guard answered.insert(ObjectIdentifier(windowClass)).inserted, let method = class_getInstanceMethod(windowClass, escape) else { return }
            typealias Answer = @convention(c) (NSWindow, Selector, Any?) -> Void
            let inherited = unsafeBitCast(method_getImplementation(method), to: Answer.self)
            let answer: @convention(block) (NSWindow, Any?) -> Void = { window, sender in
                let used = MainActor.assumeIsolated {
                    let here = all.allObjects.filter { $0.window === window }
                    // AppKit's own answer beeps, and the page is silent on a key it has no use for. A full screen window still gets it, as Escape can leave full screen.
                    return here.contains { $0.stop() } || (!here.isEmpty && !window.styleMask.contains(.fullScreen))
                }
                if !used { inherited(window, escape, sender) }
            }
            class_addMethod(windowClass, escape, imp_implementationWithBlock(answer), method_getTypeEncoding(method))
        }

        /// A web view passes on a key its page did not use, but the page's own widget frame never hands its keys to the document, so the widget keeps the key.
        private var inWidget: Bool {
            var view = window?.firstResponder as? NSView
            while let current = view, !(current is WidgetWebView) { view = current.superview }
            return view != nil
        }

        /// The page's test: a busy chat that is not a draft. True when the key was used.
        private func stop() -> Bool {
            guard let model, model.chat != nil, model.busy, !inWidget else { return false }
            Task { await model.stop() }
            return true
        }
    }
}
#endif
