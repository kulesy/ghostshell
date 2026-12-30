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
        if view.colors?.ground != ground || view.colors?.tint != tint {
            view.colors = (ground, tint)
            view.color = Self.blend(ground, tint, context.environment)
        }
        view.fill()
    }

    /// The tint laid over the ground as one solid colour, worked out again whenever the field's appearance changes.
    private static func blend(_ ground: Color, _ tint: Color, _ environment: EnvironmentValues) -> NSColor {
        NSColor(name: nil) { appearance in
            var env = environment
            env.colorScheme = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            let under = ground.resolve(in: env), over = tint.resolve(in: env)
            let mix = { (u: Float, o: Float) in CGFloat(o * over.opacity + u * (1 - over.opacity)) }
            return NSColor(srgbRed: mix(under.red, over.red), green: mix(under.green, over.green), blue: mix(under.blue, over.blue), alpha: 1)
        }
    }
}

/// Sits behind the TextField and finds the NSTextField that shares its place.
final class FieldSurfaceView: NSView {
    var colors: (ground: Color, tint: Color)?
    var color: NSColor = .clear
    private weak var field: NSTextField? {
        didSet { if field !== oldValue { watch() } }
    }
    private var watches: [NSKeyValueObservation] = []
    private weak var watched: NSWindow?
    private var painting = false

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
        let place = convert(bounds, to: nil)
        if field.map({ $0.window !== window || !Self.matches($0, place) }) ?? true { field = find(place) }
        if field?.window !== watched { watch() }
        paint()
    }

    /// While the field is being edited its editor draws the text, already at Text's weight but 2pt further in over a fill, so the fill is only on between edits. Each set here comes back through the watch, so it is skipped while one is under way.
    private func paint() {
        guard let field, !painting else { return }
        let fill = field.currentEditor() == nil
        guard fill ? field.backgroundColor !== color || !field.drawsBackground : field.drawsBackground else { return }
        painting = true
        defer { painting = false }
        field.drawsBackground = fill
        if fill { field.backgroundColor = color }
    }

    /// SwiftUI turns the field's fill off whenever it updates the field, such as when editing ends, and a picture can be drawn straight after, so the fill goes back on at once rather than on the next pass. A change of first responder starts or ends an edit.
    private func watch() {
        let repaint: @Sendable () -> Void = { [weak self] in MainActor.assumeIsolated { self?.paint() } }
        watched = field?.window
        watches = field.map { [$0.observe(\.drawsBackground) { _, _ in repaint() }, $0.observe(\.backgroundColor) { _, _ in repaint() }] } ?? []
        if let watched { watches.append(watched.observe(\.firstResponder) { _, _ in repaint() }) }
    }

    private func find(_ place: NSRect) -> NSTextField? {
        var ancestor = superview
        while let view = ancestor {
            if let found = Self.search(view, place) { return found }
            ancestor = view.superview
        }
        return nil
    }

    private static func search(_ view: NSView, _ place: NSRect) -> NSTextField? {
        if let field = view as? NSTextField, matches(field, place) { return field }
        for sub in view.subviews { if let found = search(sub, place) { return found } }
        return nil
    }

    /// Each one's middle sits inside the other, so a bigger field under this one, or a smaller one beside it, is passed over.
    private static func matches(_ field: NSTextField, _ place: NSRect) -> Bool {
        let rect = field.convert(field.bounds, to: nil)
        return !field.isHidden && rect.contains(NSPoint(x: place.midX, y: place.midY)) && place.contains(NSPoint(x: rect.midX, y: rect.midY))
    }
}
#endif
