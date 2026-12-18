import SwiftUI

/// The mark the page's `.shell-spin` draws while a chat works: the plates turn half a round and open round the eye, then close, every 2200 ms.
/// The keyframes are `shell-turn`, `shell-open`, `shell-glow` and `shell-core` in `public/ghost.css`. One Canvas draws it, so a frame lays nothing out.
/// It stands still, as the closed mark, under Reduce Motion and while a test run asks for stillness.
struct ShellSpin: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion || LiveMotion.still || LiveMotion.shellStill {
                ShellFrame(phase: 0)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { ShellFrame(phase: $0.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period) }
            }
        }
        // The plates open past the 24 unit box, as the page's `overflow: visible` lets them, so the canvas is larger than the space the mark takes.
        .frame(width: size * ShellFrame.reach, height: size * ShellFrame.reach)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let period = 2.2
}

private struct ShellFrame: View {
    let phase: Double

    static let reach = 1.5

    var body: some View {
        // The canvas closure may run off the main actor, so what it draws with is read here and passed in.
        let plates = Color.ghost.foreground
        let values = ShellTiming.values(phase)
        let (reach, tall, wide) = (Self.reach, ShellPlates.tall, ShellPlates.wide)
        Canvas { context, canvas in
            let k = canvas.width / (24 * reach)
            context.translateBy(x: canvas.width * (1 - 1 / reach) / 2, y: canvas.height * (1 - 1 / reach) / 2)
            context.scaleBy(x: k, y: k)

            func disc(_ r: CGFloat, scale: CGFloat = 1) -> Path { Path(ellipseIn: CGRect(x: 12 - r * scale, y: 12 - r * scale, width: 2 * r * scale, height: 2 * r * scale)) }
            context.fill(disc(10, scale: values.coreScale), with: .color(ShellTiming.core.opacity(values.core)))
            let about = CGAffineTransform(translationX: 12, y: 12)
            let spin = about.rotated(by: values.turn * .pi / 180).translatedBy(x: -12, y: -12)
            for (quarter, plate, centre) in [(0.0, tall, ShellTiming.tallCentre), (90, wide, ShellTiming.wideCentre), (180, tall, ShellTiming.tallCentre), (270, wide, ShellTiming.wideCentre)] {
                let scale = 1 - 0.35 * values.open
                let shrink = CGAffineTransform(translationX: 12, y: centre).scaledBy(x: scale, y: scale).translatedBy(x: -12, y: -centre)
                let lift = CGAffineTransform(translationX: 0, y: -6.8 * values.open)
                let place = about.rotated(by: quarter * .pi / 180).translatedBy(x: -12, y: -12)
                context.fill(plate.applying(shrink).applying(lift).applying(place).applying(spin), with: .color(plates))
            }
            context.fill(disc(4.3), with: .color(ShellTiming.socket))
            context.fill(disc(3.8), with: .color(Color.white.opacity(0.55 * values.glow)))
            context.fill(disc(2.5), with: .color(Color.white.opacity(0.99)))
        }
    }
}

/// The page's keyframes and colours for one frame, as plain numbers.
private enum ShellTiming {
    struct Values { var turn, open, glow, core, coreScale: Double }

    /// The plates' fill boxes are centred on x 12 and these y values, which the page scales them about.
    static let tallCentre: CGFloat = 4.335
    static let wideCentre: CGFloat = 4.085

    // NOTE: [15 Dec 2026] EK - Keep these in step with --socket and --core in public/ghost.css. Nothing checks that they match.
    static let socket = Color(light: .init(0.25), dark: .init(0.15))
    static let core = Color(light: .init(0.25, alpha: 0.10), dark: .init(0.955, alpha: 0.42))

    static func values(_ phase: Double) -> Values {
        let turnEase = (0.65, 0.0, 0.35, 1.0), openEase = (0.25, 1.0, 0.5, 1.0), glowEase = (0.42, 0.0, 0.58, 1.0)
        return Values(
            turn: at(phase, [(0, 0), (0.18, 0), (0.66, 180), (1, 180)], turnEase),
            open: at(phase, [(0, 0), (0.15, 0), (0.30, 1), (0.56, 1), (0.84, 0), (1, 0)], openEase),
            glow: at(phase, [(0, 0), (0.06, 0), (0.30, 1), (0.60, 1), (0.88, 0), (1, 0)], glowEase),
            core: at(phase, [(0, 0), (0.16, 0), (0.34, 1), (0.58, 1), (1, 0)], openEase),
            coreScale: at(phase, [(0, 0.3), (0.16, 0.3), (0.34, 1), (0.58, 1), (1, 0.3)], openEase))
    }

    /// The value at `progress` between keyframes, each pair eased the way CSS eases one.
    private static func at(_ progress: Double, _ frames: [(Double, Double)], _ ease: (Double, Double, Double, Double)) -> Double {
        guard let next = frames.firstIndex(where: { progress <= $0.0 }), next > 0 else { return frames[0].1 }
        let (from, to) = (frames[next - 1], frames[next])
        return from.1 + (to.1 - from.1) * bezier((progress - from.0) / (to.0 - from.0), ease)
    }

    private static func bezier(_ x: Double, _ points: (Double, Double, Double, Double)) -> Double {
        let (x1, y1, x2, y2) = points
        let (cx, cy) = (3 * x1, 3 * y1)
        let (bx, by) = (3 * (x2 - x1) - cx, 3 * (y2 - y1) - cy)
        let (ax, ay) = (1 - cx - bx, 1 - cy - by)
        var t = x
        for _ in 0..<8 {
            let slope = (3 * ax * t + 2 * bx) * t + cx
            if slope == 0 { break }
            t = min(1, max(0, t - (((ax * t + bx) * t + cx) * t - x) / slope))
        }
        return ((ay * t + by) * t + cy) * t
    }
}
