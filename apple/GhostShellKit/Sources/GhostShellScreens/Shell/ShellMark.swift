import SwiftUI

/// The GhostShell mark: four plates round one eye. Ported from `public/ui/shell.js`, on the same 24-unit box.
/// The plates follow the text colour. The socket and eye are the page's `--socket` and `--eye`.
public struct ShellMark: View {
    private let pose: ShellPose

    public init() { pose = ShellPose() }
    init(pose: ShellPose) { self.pose = pose }

    public var body: some View {
        GeometryReader { box in
            let unit = min(box.size.width, box.size.height) / 24
            ZStack {
                disc(10, Color.ghost.core, unit).scaleEffect(0.3 + 0.7 * pose.core).opacity(pose.core)
                ShellPlates(open: pose.open).fill(.primary).rotationEffect(.degrees(pose.turn))
                disc(4.3, Color.ghost.socket, unit)
                disc(3.8, Color.ghost.eye.opacity(0.55), unit).opacity(pose.glow)
                disc(2.5, Color.ghost.eye, unit)
            }
            .frame(width: box.size.width, height: box.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func disc(_ radius: CGFloat, _ color: Color, _ unit: CGFloat) -> some View {
        Circle().fill(color).frame(width: radius * 2 * unit, height: radius * 2 * unit)
    }
}

/// How far each part of the mark has moved. At rest only the empty pane's mark glows.
struct ShellPose: Equatable {
    var turn = 0.0
    var open = 0.0
    var glow = 0.0
    var core = 0.0
    /// How far the empty pane's mark floats up, from 0 to 1.
    var lift = 0.0

    static let emblem = ShellPose(glow: 0.35)

    /// The empty pane's mark this many seconds in, from the `emblem-*` keyframes in `public/ghost.css`.
    static func emblem(at seconds: Double) -> ShellPose {
        let turn = UnitCurve.bezier(startControlPoint: .init(x: 0.65, y: 0), endControlPoint: .init(x: 0.35, y: 1))
        let spring = UnitCurve.bezier(startControlPoint: .init(x: 0.25, y: 1), endControlPoint: .init(x: 0.5, y: 1))
        let ease = UnitCurve.bezier(startControlPoint: .init(x: 0.42, y: 0), endControlPoint: .init(x: 0.58, y: 1))
        let long = seconds.truncatingRemainder(dividingBy: 12) / 12 * 100
        let short = seconds.truncatingRemainder(dividingBy: 6) / 6 * 100
        return ShellPose(turn: 180 * rise(long, 3.3, 12.1, turn),
                         open: rise(long, 2.75, 5.5, spring) - rise(long, 10.27, 15.4, spring),
                         glow: 0.35 + 0.65 * (rise(long, 1.1, 5.5, ease) - rise(long, 11, 16.13, ease)),
                         core: rise(long, 2.93, 6.23, spring) - rise(long, 10.63, 18.33, spring),
                         lift: rise(short, 0, 50, ease) - rise(short, 50, 100, ease))
    }

    private static func rise(_ now: Double, _ from: Double, _ to: Double, _ curve: UnitCurve) -> Double {
        curve.value(at: min(max((now - from) / (to - from), 0), 1))
    }
}

struct ShellPlates: Shape {
    /// 0 is shut. At 1 each plate sits 6.8 units out at 65% of its size.
    var open = 0.0

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * unit, y: rect.midY - 12 * unit)
        var all = Path()
        for (turn, plate) in [(0.0, Self.tall), (90, Self.wide), (180, Self.tall), (270, Self.wide)] {
            let (middle, scale) = (plate.boundingRect, 1 - 0.35 * open)
            let place = CGAffineTransform(translationX: 12, y: 12).rotated(by: turn * .pi / 180).translatedBy(x: -12, y: -12)
                .translatedBy(x: middle.midX, y: middle.midY - 6.8 * open).scaledBy(x: scale, y: scale).translatedBy(x: -middle.midX, y: -middle.midY)
            all.addPath(plate.applying(place))
        }
        return all.applying(CGAffineTransform(scaleX: unit, y: unit)).applying(CGAffineTransform(translationX: origin.x, y: origin.y))
    }

    private static let tall = plate(top: 0.5, shoulder: (16.66, 6.56), left: (7.34, 6.56), tipControlRight: (14, 3.88), tipControlLeft: (10, 3.88))
    private static let wide = plate(top: 0, shoulder: (16.67, 6.55), left: (7.33, 6.55), tipControlRight: (13.95, 3.65), tipControlLeft: (10.05, 3.65))

    private static func plate(top: CGFloat, shoulder: (CGFloat, CGFloat), left: (CGFloat, CGFloat),
                              tipControlRight: (CGFloat, CGFloat), tipControlLeft: (CGFloat, CGFloat)) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 8.95, y: 8.17))
        p.addLine(to: CGPoint(x: 12, y: 6.91))
        p.addLine(to: CGPoint(x: 15.05, y: 8.17))
        p.addLine(to: CGPoint(x: shoulder.0, y: shoulder.1))
        p.addQuadCurve(to: CGPoint(x: 12, y: top), control: CGPoint(x: tipControlRight.0, y: tipControlRight.1))
        p.addQuadCurve(to: CGPoint(x: left.0, y: left.1), control: CGPoint(x: tipControlLeft.0, y: tipControlLeft.1))
        p.closeSubpath()
        return p
    }
}
