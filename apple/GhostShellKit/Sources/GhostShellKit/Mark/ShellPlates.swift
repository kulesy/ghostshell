import SwiftUI

/// The four plates of the GhostShell mark, on the page's 24-unit box. It lives here because the watch app and its complication link only this library.
public struct ShellPlates: Shape {
    /// 0 is shut. At 1 each plate sits 6.8 units out at 65% of its size.
    public var open: Double

    public init(open: Double = 0) { self.open = open }

    public func path(in rect: CGRect) -> Path {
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

    public static let tall = plate(top: 0.5, shoulder: (16.66, 6.56), left: (7.34, 6.56), tipControlRight: (14, 3.88), tipControlLeft: (10, 3.88))
    public static let wide = plate(top: 0, shoulder: (16.67, 6.55), left: (7.33, 6.55), tipControlRight: (13.95, 3.65), tipControlLeft: (10.05, 3.65))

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
