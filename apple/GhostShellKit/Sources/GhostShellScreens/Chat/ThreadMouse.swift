#if os(macOS)
import AppKit
import SwiftUI

/// Takes the mouse over the thread's text: a press, a drag, a double and a triple click, shift click, and Command-C and Command-' for the selection.
/// It answers a hit only for a left press on text, so a right click, the wheel and every button pass through to SwiftUI.
struct ThreadMouseLayer: NSViewRepresentable {
    let selection: ThreadSelection
    @Environment(\.openURL) private var openURL

    func makeNSView(context: Context) -> ThreadMouseView {
        selection.openLink = { [openURL] url in openURL(url) }
        return ThreadMouseView(selection)
    }

    func updateNSView(_ view: ThreadMouseView, context: Context) {
        selection.openLink = { [openURL] url in openURL(url) }
    }
}

final class ThreadMouseView: NSView {
    private let selection: ThreadSelection
    private var monitor: Any?
    private var start = CGPoint.zero
    /// Where the last press or drag event was, in the window, which a pull follows as the thread scrolls under it.
    private var lastInWindow = CGPoint.zero
    private var moved = false
    private var pulling: Task<Void, Never>?

    init(_ selection: ThreadSelection) {
        self.selection = selection
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown, !event.modifierFlags.contains(.control) else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) && !selection.overButton(local) && !selection.overBadge(local) && selection.leaf(at: local) != nil ? self : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        // A press away from the text clears the selection, as it does on the page.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let (eventWindow, location) = (event.window, event.locationInWindow)
            MainActor.assumeIsolated { self?.pressed(in: eventWindow, at: location) }
            return event
        }
    }

    private func pressed(in eventWindow: NSWindow?, at location: CGPoint) {
        guard eventWindow === window else { return }
        let point = convert(location, from: nil)
        let inside = bounds.contains(point)
        if !(inside && (selection.leaf(at: point) != nil || selection.overButton(point))) { selection.clear() }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)
        start = point
        lastInWindow = event.locationInWindow
        moved = false
        selection.dragging = true
        switch event.clickCount {
        case 1: selection.press(at: point, extend: event.modifierFlags.contains(.shift))
        case 2: selection.selectWord(at: point)
        default: selection.selectBlock(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        lastInWindow = event.locationInWindow
        guard moved || hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
        moved = true
        selection.drag(to: point)
        pull()
    }

    override func mouseUp(with event: NSEvent) {
        pulling?.cancel()
        pulling = nil
        let link = !moved && event.clickCount == 1 && !event.modifierFlags.contains(.shift) ? selection.link(at: convert(event.locationInWindow, from: nil)) : nil
        selection.release()
        if let link { selection.openLink(link) }
    }

    /// Past the top or bottom edge of the thread, the thread scrolls while the drag holds there.
    private func pull() {
        guard pulling == nil, edge() != 0 else { return }
        pulling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.step() else { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.pulling = nil
        }
    }

    private func pointer() -> CGPoint {
        convert(lastInWindow, from: nil)
    }

    /// How far past the nearest edge of the thread the pointer is, zero when it is inside.
    private func edge() -> CGFloat {
        let view = selection.viewport
        let y = pointer().y
        if y < view.minY + 24 { return max(y - (view.minY + 24), -48) }
        if y > view.maxY - 24 { return min(y - (view.maxY - 24), 48) }
        return 0
    }

    private func step() -> Bool {
        let push = edge()
        guard push != 0 else { return false }
        selection.scrollTo(max(selection.viewport.minY + push, 0))
        selection.drag(to: pointer())
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Caps Lock is no modifier of the shortcut.
        guard selection.hasSelection, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c":
            // A selection in a text field is that field's to copy.
            if let field = window?.firstResponder as? NSText, field.selectedRange.length > 0 { return false }
            selection.copy()
            return true
        case "'":
            selection.quote()
            return true
        default:
            return false
        }
    }

    /// Edit > Copy reaches this view only while it holds the focus, so a text field or the composer in focus copies its own text.
    @objc func copy(_ sender: Any?) { selection.copy() }
}

extension ThreadMouseView: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(copy(_:)) ? selection.hasSelection : true
    }
}
#endif
