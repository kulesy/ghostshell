import SwiftUI

extension View {
    /// Fills a TextField's AppKit field with the colour behind it. A field with no fill of its own draws its text heavier than Text does whenever it isn't being edited, and a filled one draws it at the same weight. Put it on the TextField itself, before any padding. `ground` is the solid colour under the field, and `tint` is a see-through fill the field's box lays over it.
    func fieldSurface(_ ground: Color, tint: Color = .clear) -> some View {
        #if os(macOS)
        background(FieldSurface(ground: ground, tint: tint))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct FieldSurface: NSViewRepresentable {
    let ground: Color
    let tint: Color

    func makeNSView(context: Context) -> FieldSurfaceView { FieldSurfaceView() }

    func updateNSView(_ view: FieldSurfaceView, context: Context) {
        let under = ground.resolve(in: context.environment), over = tint.resolve(in: context.environment)
        let mix = { (u: Float, o: Float) in CGFloat(o * over.opacity + u * (1 - over.opacity)) }
        view.color = NSColor(srgbRed: mix(under.red, over.red), green: mix(under.green, over.green), blue: mix(under.blue, over.blue), alpha: 1)
        view.fill()
    }
}

/// Sits behind the TextField and finds the NSTextField under its own middle.
final class FieldSurfaceView: NSView {
    var color: NSColor = .clear
    private weak var field: NSTextField?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fill()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fill()
    }

    /// The field is laid out beside this view, so it is looked for once the current pass is done.
    func fill() {
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    private func apply() {
        guard window != nil else { return }
        let mid = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        if field.map({ $0.window !== window || !Self.covers($0, mid) }) ?? true { field = find(mid) }
        guard let field, field.backgroundColor != color || !field.drawsBackground else { return }
        field.drawsBackground = true
        field.backgroundColor = color
    }

    private func find(_ mid: NSPoint) -> NSTextField? {
        var ancestor = superview
        while let view = ancestor {
            if let found = Self.search(view, mid) { return found }
            ancestor = view.superview
        }
        return nil
    }

    private static func search(_ view: NSView, _ mid: NSPoint) -> NSTextField? {
        if let field = view as? NSTextField, covers(field, mid) { return field }
        for sub in view.subviews { if let found = search(sub, mid) { return found } }
        return nil
    }

    private static func covers(_ field: NSTextField, _ mid: NSPoint) -> Bool {
        !field.isHidden && field.convert(field.bounds, to: nil).contains(mid)
    }
}
#endif
