#if os(macOS)
import AppKit
import SwiftUI

/// A dim drawn by AppKit, over an AppKit list that paints above any SwiftUI overlay.
struct AppKitScrim: NSViewRepresentable {
    var color: NSColor

    func makeNSView(context: Context) -> ScrimView { ScrimView() }
    func updateNSView(_ view: ScrimView, context: Context) { view.color = color }
}

/// Carries a pane's dim up over the title bar, which draws above the window's content. It goes behind the pane's own scrim.
struct TitleBarScrim: NSViewRepresentable {
    var color: NSColor
    var onClick: () -> Void

    func makeNSView(context: Context) -> TitleBarProbe { TitleBarProbe() }

    func updateNSView(_ view: TitleBarProbe, context: Context) {
        view.strip.color = color
        view.strip.onClick = onClick
        view.needsLayout = true
    }

    static func dismantleNSView(_ view: TitleBarProbe, coordinator: ()) { view.strip.removeFromSuperview() }
}

/// Clicks pass through unless it has something to do with them.
final class ScrimView: NSView {
    var color = NSColor.clear { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill(using: .sourceOver)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { onClick == nil ? nil : super.hitTest(point) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// Fills the pane, and keeps a strip over whatever is above it on the window's frame view.
final class TitleBarProbe: NSView {
    let strip = ScrimView()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsLayout = true }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }
    override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); needsLayout = true }

    override func layout() {
        super.layout()
        // NOTE: [22 Dec 2026] EK - The title bar is outside the content view, so only a view on the frame view can cover it.
        guard let frameView = window?.contentView?.superview else { return strip.removeFromSuperview() }
        let pane = convert(bounds, to: frameView)
        let height = frameView.isFlipped ? pane.minY : frameView.bounds.maxY - pane.maxY
        if strip.superview !== frameView { frameView.addSubview(strip, positioned: .above, relativeTo: nil) }
        strip.frame = NSRect(x: pane.minX, y: frameView.isFlipped ? 0 : pane.maxY, width: pane.width, height: max(height, 0))
    }
}

extension NSColor {
    /// What a system alert lays over its window, read from the CI shots on macOS 27, so the list matches the rest.
    static var alertDim: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let grey: CGFloat = dark ? 20 / 255 : 174 / 255
            return NSColor(srgbRed: grey, green: grey, blue: grey, alpha: dark ? 0.57 : 0.63)
        }
    }
}
#endif
