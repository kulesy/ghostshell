#if os(macOS)
import AppKit
import CoreImage
import SwiftUI

/// Stands the navigator's layer over the whole window, title bar and sidebar included, which a SwiftUI overlay on one pane cannot reach.
struct WindowLayerInstaller: NSViewRepresentable {
    let layer: AnyView?
    let blur: Bool
    let keys: (LayerKey) -> Bool

    func makeNSView(context: Context) -> LayerAnchor { LayerAnchor() }

    func updateNSView(_ anchor: LayerAnchor, context: Context) {
        anchor.content = layer
        anchor.blur = blur
        anchor.keys = keys
        anchor.apply()
    }

    static func dismantleNSView(_ anchor: LayerAnchor, coordinator: ()) {
        anchor.content = nil
        anchor.apply()
    }
}

/// A zero-size view that knows the window, and puts the layer in the window's frame view while there is content.
final class LayerAnchor: NSView {
    var content: AnyView?
    var blur = false
    var keys: (LayerKey) -> Bool = { _ in false }
    private var host: WindowLayerView?
    private weak var returnFocusTo: NSResponder?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    func apply() {
        guard let content else { takeDown(); return }
        guard let window, let frame = window.contentView?.superview else { return }
        if host == nil {
            let created = WindowLayerView(rootView: content)
            created.configure()
            created.frame = frame.bounds
            created.autoresizingMask = [.width, .height]
            frame.addSubview(created, positioned: .above, relativeTo: nil)
            returnFocusTo = window.firstResponder
            window.makeFirstResponder(created)
            host = created
            // The keys are the layer's wherever the focus is, as they are in the page's modal viewer.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.takes(event) ?? false } ? nil : event
            }
        }
        host?.rootView = content
        host?.setBlur(blur)
    }

    private var holdsKeys: Bool {
        guard let host else { return false }
        return (host.window?.firstResponder as? NSView)?.isDescendant(of: host) ?? false
    }

    /// Whether the layer used the key. A key for another window, such as Quick Look's panel, is left alone.
    func takes(_ event: NSEvent) -> Bool {
        guard let host, let window = host.window, (event.window ?? NSApp.keyWindow ?? window) === window else { return false }
        // Focus that slipped behind the layer comes back, so nothing typed reaches what it covers.
        if !holdsKeys { window.makeFirstResponder(host) }
        return LayerKey(event).map(keys) ?? false
    }

    private func takeDown() {
        guard let host else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let window = host.window
        let holdsKeys = holdsKeys
        host.removeFromSuperview()
        self.host = nil
        // Only a layer that holds the keys gives them back, so a click elsewhere in the window is not undone.
        guard holdsKeys, let window else { return }
        let back = returnFocusTo.flatMap { ($0 as? NSView)?.window === window ? $0 : nil }
        window.makeFirstResponder(back ?? window.contentView)
    }
}

/// The hosting view itself is the first responder, so SwiftUI's own responders, such as a Quick Look preview, stay in the chain.
final class WindowLayerView: NSHostingView<AnyView> {
    static let identifier = NSUserInterfaceItemIdentifier("gs-window-layer")

    func configure() {
        identifier = Self.identifier
        sizingOptions = []
        // The page's layers start at the top of the window, so the title bar takes no room from them.
        safeAreaRegions = []
        // AppKit ignores backgroundFilters without this.
        layerUsesCoreImageFilters = true
        wantsLayer = true
    }

    override var acceptsFirstResponder: Bool { true }

    func setBlur(_ on: Bool) {
        // The page blurs what is behind its viewer by 4px.
        layer?.backgroundFilters = on ? CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 4]).map { [$0] } : nil
    }

    // The traffic lights stay usable, and everything else under the layer is blocked.
    override func hitTest(_ point: NSPoint) -> NSView? {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = window?.standardWindowButton(kind), button.superview != nil, button.convert(button.bounds, to: superview).contains(point) { return nil }
        }
        return super.hitTest(point)
    }
}

private extension LayerKey {
    init?(_ event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        switch event.keyCode {
        case 53: self = .escape
        case 123: self = .left
        case 124: self = .right
        case 126: self = .up
        case 125: self = .down
        case 116: self = .pageUp
        case 121: self = .pageDown
        case 115: self = .home
        case 119: self = .end
        case 48: self = event.modifierFlags.contains(.shift) ? .backTab : .tab
        case 36, 76, 49: self = .activate
        default: return nil
        }
    }
}
#endif
