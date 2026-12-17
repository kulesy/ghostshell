import SwiftUI

// The scale shown is relative to a fitted picture: no smaller than fit, and no larger than 4 times fit or the picture's own size, whichever is more.
#if os(macOS)
import AppKit

struct ZoomCanvas: NSViewRepresentable {
    let image: NSImage
    let alt: String
    let controller: ZoomController
    let onBackdrop: () -> Void

    func makeNSView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView(image: image, alt: alt)
        view.onBackdrop = onBackdrop
        view.onChange = { [weak controller] atFit, canToggle in controller?.update(atFit: atFit, canToggle: canToggle) }
        controller.toggleHandler = { [weak view] in view?.toggle(at: nil) }
        controller.panHandler = { [weak view] key in view?.pan(key) }
        return view
    }

    func updateNSView(_ view: ZoomScrollView, context: Context) { view.onBackdrop = onBackdrop }
}

/// A scroll view that pinches and smart-magnifies the way Preview does. It stays fitted to its size until the person zooms.
final class ZoomScrollView: NSScrollView {
    var onBackdrop: (() -> Void)?
    var onChange: ((Bool, Bool) -> Void)?
    private let imageSize: NSSize
    private let canvas: CanvasView
    private var fit: CGFloat = 1
    private var placed = false
    private var last: (atFit: Bool, canToggle: Bool)?
    private var press: (start: NSPoint, last: NSPoint, backdrop: Bool, travelled: CGFloat)?
    private var settling: Task<Void, Never>?

    init(image: NSImage, alt: String) {
        imageSize = NSSize(width: max(image.size.width, 1), height: max(image.size.height, 1))
        canvas = CanvasView(image: image, size: imageSize)
        super.init(frame: .zero)
        let clip = CenteringClipView()
        clip.drawsBackground = false
        contentView = clip
        documentView = canvas
        canvas.setAccessibilityLabel(alt)
        canvas.onDoubleClick = { [weak self] point in self?.toggle(at: point) }
        drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        allowsMagnification = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var atFit: Bool { abs(magnification - fit) < 0.002 }
    private var canToggle: Bool { fit < 0.999 }

    /// A fitted picture keeps the page's `.viewer-stage` padding: 0.25rem above, 1rem each side and 0.5rem below.
    override func layout() {
        super.layout()
        let rem = GhostMetrics.current.rem
        let room = NSSize(width: bounds.width - 2 * rem, height: bounds.height - 0.75 * rem)
        guard room.width > 1, room.height > 1 else { return }
        let wasFit = !placed || atFit
        fit = min(1, room.width / imageSize.width, room.height / imageSize.height)
        minMagnification = fit
        maxMagnification = max(4 * fit, 1)
        if wasFit, abs(magnification - fit) > 0.0001 { magnification = fit }
        placed = true
        report()
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        report()
    }

    override func smartMagnify(with event: NSEvent) { toggle(at: canvas.convert(event.locationInWindow, from: nil)) }

    /// A press starts a click or a drag. Only a click that began on the dark area and did not move closes the viewer, as the page's does.
    override func mouseDown(with event: NSEvent) {
        let at = event.locationInWindow
        press = (at, at, !canvas.bounds.contains(canvas.convert(at, from: nil)), 0)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var current = press else { return }
        let at = event.locationInWindow
        current.travelled = max(current.travelled, hypot(at.x - current.start.x, at.y - current.start.y))
        if !atFit, current.travelled > ViewerRules.dragPx { shift(-(at.x - current.last.x) / magnification, (at.y - current.last.y) / magnification) }
        current.last = at
        press = current
    }

    override func mouseUp(with event: NSEvent) {
        guard let current = press else { return }
        press = nil
        if ViewerRules.closesOnClick(startedOnBackdrop: current.backdrop, travelled: current.travelled) { onBackdrop?() }
    }

    /// Ctrl and the wheel zoom around the pointer as the page's does. The wheel alone pans a zoomed picture.
    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.control) else { super.scrollWheel(with: event); return }
        let px = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 16)
        let under = canvas.convert(event.locationInWindow, from: nil)
        magnification = min(max(magnification * ViewerRules.wheelZoom(px), minMagnification), maxMagnification)
        let now = canvas.convert(event.locationInWindow, from: nil)
        shift(under.x - now.x, under.y - now.y)
        report()
        settling?.cancel()
        settling = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            magnification = ViewerRules.settled(magnification, fit: fit)
            report()
        }
    }

    /// Moves the picture by a key's step, which only a zoomed picture does.
    func pan(_ key: LayerKey) {
        guard !atFit, let step = ViewerRules.pan(key, stage: bounds.size) else { return }
        shift(-step.width / magnification, -step.height / magnification)
    }

    /// Moves the visible part of the picture by `dx` and `dy` in its own units, to the edge at most.
    private func shift(_ dx: CGFloat, _ dy: CGFloat) {
        let clip = contentView
        let proposed = NSRect(origin: NSPoint(x: clip.bounds.origin.x + dx, y: clip.bounds.origin.y + dy), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
        reflectScrolledClipView(clip)
    }

    func toggle(at point: NSPoint?) {
        guard canToggle || !atFit else { return }
        setMagnification(atFit ? 1 : fit, centeredAt: point ?? NSPoint(x: documentVisibleRect.midX, y: documentVisibleRect.midY))
        report()
    }

    private func report() {
        // The frame keeps its size on screen at every zoom, so it is drawn again.
        canvas.needsDisplay = true
        let state = (atFit, canToggle)
        guard last?.atFit != state.0 || last?.canToggle != state.1 else { return }
        last = state
        Task { @MainActor [weak self] in self?.onChange?(state.0, state.1) }
    }
}

/// Keeps a picture smaller than the stage in the middle of it, less the page's uneven padding above and below.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView else { return rect }
        if rect.width > document.frame.width { rect.origin.x = (document.frame.width - rect.width) / 2 }
        if rect.height > document.frame.height {
            let scale = enclosingScrollView?.magnification ?? 1
            rect.origin.y = (document.frame.height - rect.height) / 2 + 0.125 * GhostMetrics.current.rem / scale
        }
        return rect
    }
}

private final class CanvasView: NSView {
    private let image: NSImage
    var onDoubleClick: ((NSPoint) -> Void)?

    init(image: NSImage, size: NSSize) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: size))
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// The page's `.viewer-img`: a card behind the picture and a hairline around it, with corners that stay the same size on screen at every zoom.
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let point = abs(convert(NSSize(width: 1, height: 1), from: nil).width)
        let size = CGRect(x: 0, y: 0, width: bounds.width / point, height: bounds.height / point)
        let frame = GhostShape(GhostRadius.md).path(in: size).applying(CGAffineTransform(scaleX: point, y: point))
        // The viewer is dark in both themes.
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            let card = NSColor(Color.ghost.card), border = NSColor(Color.ghost.border)
            context.cgContext.addPath(frame.cgPath)
            context.cgContext.clip()
            card.setFill()
            bounds.fill()
            context.imageInterpolation = .high
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            // Half of the line falls outside the clip.
            let line = NSBezierPath(cgPath: frame.cgPath)
            line.lineWidth = 2 * point
            for colour in [card, border] { colour.setStroke(); line.stroke() }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(convert(event.locationInWindow, from: nil)) } else { super.mouseDown(with: event) }
    }
}
#else
import UIKit

/// The same limits with SwiftUI gestures, for a phone or iPad where there is no scroll view to borrow.
struct ZoomCanvas: View {
    let image: UIImage
    let alt: String
    let controller: ZoomController
    let onBackdrop: () -> Void

    /// The page's side padding around the picture (`.viewer-stage`).
    private static let inset: CGFloat = 16

    @State private var scale: CGFloat = 1
    @State private var pinchBase: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragBase: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let fit = min(1, max(proxy.size.width - 2 * Self.inset, 1) / max(image.size.width, 1), proxy.size.height / max(image.size.height, 1))
            let actual = 1 / fit
            let limit = max(4, actual)
            let frame = RoundedRectangle(cornerRadius: GhostRadius.md, style: .continuous)
            Image(uiImage: image).resizable()
                .frame(width: image.size.width * fit, height: image.size.height * fit)
                .clipShape(frame)
                .background(Color.ghost.card, in: frame)
                .overlay(frame.strokeBorder(Color.ghost.border, lineWidth: 1 / scale))
                .shadow(color: .black.opacity(0.1), radius: 3, y: 4)
                .scaleEffect(scale).offset(offset)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(MagnifyGesture()
                    .onChanged { scale = min(max(pinchBase * $0.magnification, 1), limit) }
                    .onEnded { _ in
                        pinchBase = scale
                        if scale <= 1.001 { offset = .zero; dragBase = .zero }
                    })
                .simultaneousGesture(DragGesture()
                    .onChanged { if scale > 1.001 { offset = CGSize(width: dragBase.width + $0.translation.width, height: dragBase.height + $0.translation.height) } }
                    .onEnded { _ in dragBase = offset })
                .onTapGesture(count: 2) { set(scale > 1.001 ? 1 : min(2.5, limit)) }
                .onAppear {
                    controller.update(atFit: true, canToggle: actual > 1.001)
                    controller.toggleHandler = { set(scale > 1.001 ? 1 : actual) }
                }
                .onChange(of: scale) { controller.update(atFit: scale <= 1.001, canToggle: actual > 1.001) }
                .accessibilityLabel(alt)
        }
    }

    private func set(_ value: CGFloat) {
        withAnimation(.easeOut(duration: 0.2)) {
            scale = value
            pinchBase = value
            if value <= 1.001 { offset = .zero; dragBase = .zero }
        }
    }
}
#endif
