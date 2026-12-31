import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// One of the page's icons: the stroke paths `public/ui/menu.js` lists as `icons`, drawn on a square `box` wide with a round-capped stroke of `stroke`.
public struct PageIconShape: Sendable, Equatable {
    let paths: [String]
    var box: CGFloat = 24
    var stroke: CGFloat = 2

    // NOTE: [3 Dec 2026] EK - Copied from `icons` in public/ui/menu.js, so the app draws what the page draws. Nothing checks that they match.
    public static let messageSquarePlus = PageIconShape(paths: ["M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z", "M12 7v6", "M9 10h6"])
    public static let folderPlus = PageIconShape(paths: ["M12 10v6", "M9 13h6", "M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"])
    public static let folder = PageIconShape(paths: ["M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"])
    public static let folderInput = PageIconShape(paths: ["M2 9V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H20a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2h-1", "M2 13h10", "m9 16 3-3-3-3"])
    public static let laptop = PageIconShape(paths: ["M18 5a2 2 0 0 1 2 2v8.526a2 2 0 0 0 .212.897l1.068 2.127a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.068-2.127A2 2 0 0 0 4 15.526V7a2 2 0 0 1 2-2z", "M20.054 15.987H3.946"])
    public static let externalLink = PageIconShape(paths: ["M15 3h6v6", "M10 14 21 3", "M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"])
    public static let messageSquare = PageIconShape(paths: ["M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"])
    public static let pencil = PageIconShape(paths: ["M17 3a2.85 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5Z", "m15 5 4 4"])
    public static let archive = PageIconShape(paths: ["M3 3h18a1 1 0 0 1 1 1v3a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z", "M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8", "M10 12h4"])
    public static let archiveRestore = PageIconShape(paths: ["M3 3h18a1 1 0 0 1 1 1v3a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z", "M4 8v11a2 2 0 0 0 2 2h2", "M20 8v11a2 2 0 0 1-2 2h-2", "m9 15 3-3 3 3", "M12 12v9"])
    public static let x = PageIconShape(paths: ["M18 6 6 18", "m6 6 12 12"])
    public static let trash = PageIconShape(paths: ["M3 6h18", "M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6", "M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2", "M10 11v6", "M14 11v6"])
    public static let terminal = PageIconShape(paths: ["m4 17 6-6-6-6", "M12 19h8"])
    public static let file = PageIconShape(paths: ["M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z", "M14 2v4a2 2 0 0 0 2 2h4"])
    /// The Sub sessions button and tab (`LIST_TREE` in public/ui/subs.js).
    public static let listTree = PageIconShape(paths: ["M21 12h-8", "M21 6H8", "M21 18h-8", "M3 6v4c0 1.1.9 2 2 2h3", "M3 10v6c0 1.1.9 2 2 2h3"])
    /// The Subagents button and tab (`BOT` in public/ui/subagents.js).
    public static let bot = PageIconShape(paths: ["M12 8V4H8", "M6 8h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2", "M2 14h2", "M20 14h2", "M15 13v2", "M9 13v2"])
    public static let circleUser = PageIconShape(paths: ["M2 12a10 10 0 1 0 20 0 10 10 0 1 0-20 0", "M18 20a6 6 0 0 0-12 0", "M8 10a4 4 0 1 0 8 0 4 4 0 1 0-8 0"])
    public static let keyRound = PageIconShape(paths: ["M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z", "M16.5 7.5h.01"])
    public static let indentIncrease = PageIconShape(paths: ["M21 12H11", "M21 18H11", "M21 6H11", "m3 8 4 4-4 4"])
    public static let inbox = PageIconShape(paths: ["M22 12h-6l-2 3h-4l-2-3H2", "M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"])
    public static let search = PageIconShape(paths: ["M19 11a8 8 0 1 1-16 0 8 8 0 0 1 16 0z", "m21 21-4.3-4.3"])
    public static let indentDecrease = PageIconShape(paths: ["M21 12H11", "M21 18H11", "M21 6H11", "m7 8-4 4 4 4"])
    public static let pin = PageIconShape(paths: ["M12 17v5", "M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"])
    public static let chevronRight = PageIconShape(paths: ["m9 18 6-6-6-6"])
    /// The ⋯ button's three dots, which the page fills as circles and a round-capped stroke draws the same.
    public static let more = PageIconShape(paths: ["M4.5 10h.01", "M10 10h.01", "M15.5 10h.01"], box: 20, stroke: 3.2)
    public static let play = PageIconShape(paths: ["M6 3l14 9-14 9Z"])
    public static let square = PageIconShape(paths: ["M6 6h12v12H6Z"])
    public static let copy = PageIconShape(paths: ["M10 8h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2Z", "M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"])
    public static let rotateCcw = PageIconShape(paths: ["M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8", "M3 3v5h5"])
    public static let quote = PageIconShape(paths: ["M16 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z", "M5 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z"])
    /// The attach button, which `public/ui/composer.js` draws by hand on a 20 square.
    public static let plus = PageIconShape(paths: ["M10 4.25v11.5", "M4.25 10h11.5"], box: 20, stroke: 1.75)
    /// The Send button's arrow, which `public/ui/composer.js` draws by hand on a 20 square.
    public static let arrowUp = PageIconShape(paths: ["M10 16V4.5", "M5 9.5l5-5 5 5"], box: 20)
    public static let circlePlay = PageIconShape(paths: ["M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0", "m10 8 6 4-6 4Z"])
    public static let pause = PageIconShape(paths: ["M15 4h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-2a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z", "M7 4h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z"])
    public static let calendarClock = PageIconShape(paths: ["M16 14v2.2l1.6 1", "M16 2v4", "M21 7.5V6a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h3.5", "M3 10h5", "M8 2v4", "M10 16a6 6 0 1 0 12 0 6 6 0 1 0-12 0"])
    public static let calendarPlus = PageIconShape(paths: ["M8 2v4", "M16 2v4", "M21 13V6a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h8", "M3 10h18", "M16 19h6", "M19 16v6"])
    public static let chevronLeft = PageIconShape(paths: ["m15 18-6-6 6-6"])
    /// The Projects button, which `public/ui/projects.js` draws by hand on a 20 square: a rounded panel and its divider.
    public static let panelLeft = PageIconShape(paths: ["M5 3.75H15A2.25 2.25 0 0 1 17.25 6V14A2.25 2.25 0 0 1 15 16.25H5A2.25 2.25 0 0 1 2.75 14V6A2.25 2.25 0 0 1 5 3.75Z", "M7.75 4v12"], box: 20, stroke: 1.6)
    /// The sidebar header's two buttons, which the page draws in a 20 box of their own.
    public static let headerPlus = PageIconShape(paths: ["M10 4v12", "M4 10h12"], box: 20, stroke: 1.8)
    public static let headerFind = PageIconShape(paths: ["M3 8.5a5.5 5.5 0 1 0 11 0 5.5 5.5 0 1 0-11 0", "M12.6 12.6 17 17"], box: 20, stroke: 1.8)

    /// The file panel's own icons, which `public/ui/file-view.js` and `public/ui/viewer.js` draw by hand on a 20 square.
    public static let download = PageIconShape(paths: ["M10 3.5v9M6 8.5l4 4 4-4M4 15.5h12"], box: 20, stroke: 1.8)
    public static let code = PageIconShape(paths: ["M7.5 6 3.5 10l4 4M12.5 6l4 4-4 4"], box: 20, stroke: 1.8)
    public static let page = PageIconShape(paths: ["M6 3.5h5.5L15 7v9a.5.5 0 0 1-.5.5H6a.5.5 0 0 1-.5-.5V4a.5.5 0 0 1 .5-.5ZM11 3.5V7h4M8 10.5h4M8 13h4"], box: 20, stroke: 1.8)
    public static let newTab = PageIconShape(paths: ["M8.5 5H5.5A1.5 1.5 0 0 0 4 6.5v8A1.5 1.5 0 0 0 5.5 16h8a1.5 1.5 0 0 0 1.5-1.5v-3M11.5 4H16v4.5M16 4l-6 6"], box: 20, stroke: 1.8)

    var path: Path {
        var all = Path()
        for d in paths { all.addPath(SVGPath.path(d)) }
        return all
    }
}

/// An icon of the page, drawn as a stroke in the surrounding foreground style. The page sizes menu and button icons at 16 by 16.
public struct PageIcon: View {
    let shape: PageIconShape
    var size: CGFloat

    public init(_ shape: PageIconShape, size: CGFloat = 16) {
        (self.shape, self.size) = (shape, size)
    }

    public var body: some View {
        let scale = size / shape.box
        // A path and not a Canvas, which the Mac shots draw upside down in the search dialog.
        shape.path.applying(CGAffineTransform(scaleX: scale, y: scale))
            .stroke(style: StrokeStyle(lineWidth: shape.stroke * scale, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

extension PageIconShape {
    /// A template image of the icon, for a menu item, which takes an image and not a view.
    func image(size: CGFloat = 16) -> Image {
        let scale = size / box
        let cg = path.applying(CGAffineTransform(scaleX: scale, y: scale)).cgPath
        func draw(_ context: CGContext) {
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(stroke * scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(cg)
            context.strokePath()
        }
        #if canImport(UIKit)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { draw($0.cgContext) }
        return Image(uiImage: picture.withRenderingMode(.alwaysTemplate))
        #else
        let picture = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context)
            return true
        }
        picture.isTemplate = true
        return Image(nsImage: picture)
        #endif
    }
}

extension Label where Title == Text, Icon == Image {
    /// A menu item that carries one of the page's icons.
    init(_ title: String, page icon: PageIconShape) {
        self.init { Text(title) } icon: { icon.image() }
    }
}

/// Reads the path data of an SVG `d` attribute into a SwiftUI path: M L H V C S Q A Z, absolute and relative, with an arc as cubic curves.
/// Any other command, such as T, ends the path there.
enum SVGPath {
    enum Segment: Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(to: CGPoint, c1: CGPoint, c2: CGPoint)
        case close
    }

    static func path(_ d: String) -> Path {
        var path = Path()
        for segment in segments(d) {
            switch segment {
            case .move(let p): path.move(to: p)
            case .line(let p): path.addLine(to: p)
            case .curve(let to, let c1, let c2): path.addCurve(to: to, control1: c1, control2: c2)
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    static func segments(_ d: String) -> [Segment] {
        var reader = Reader(Array(d.unicodeScalars))
        var out: [Segment] = []
        var current = CGPoint.zero, start = CGPoint.zero
        // The last control point, for S and Q's reflection, and which command made it.
        var control = CGPoint.zero
        var last: Character = " "
        var command: Character = " "
        while true {
            reader.skipSeparators()
            if reader.done { break }
            if let letter = reader.letter() { command = letter } else if command == " " { break }
            let relative = command.isLowercase
            let upper = Character(command.uppercased())
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y) }
            switch upper {
            case "Z":
                out.append(.close)
                current = start
            case "M", "L":
                guard let x = reader.number(), let y = reader.number() else { return out }
                let p = point(x, y)
                if upper == "M" { out.append(.move(p)); start = p; command = relative ? "l" : "L" } else { out.append(.line(p)) }
                current = p
            case "H":
                guard let x = reader.number() else { return out }
                current = CGPoint(x: relative ? current.x + x : x, y: current.y)
                out.append(.line(current))
            case "V":
                guard let y = reader.number() else { return out }
                current = CGPoint(x: current.x, y: relative ? current.y + y : y)
                out.append(.line(current))
            case "C", "S":
                var c1: CGPoint
                if upper == "C" {
                    guard let a = reader.number(), let b = reader.number() else { return out }
                    c1 = point(a, b)
                } else {
                    c1 = "CS".contains(last.uppercased()) ? CGPoint(x: 2 * current.x - control.x, y: 2 * current.y - control.y) : current
                }
                guard let a = reader.number(), let b = reader.number(), let x = reader.number(), let y = reader.number() else { return out }
                let c2 = point(a, b), to = point(x, y)
                out.append(.curve(to: to, c1: c1, c2: c2))
                control = c2
                current = to
            case "Q":
                guard let a = reader.number(), let b = reader.number(), let x = reader.number(), let y = reader.number() else { return out }
                let q = point(a, b), to = point(x, y)
                out.append(.curve(to: to, c1: CGPoint(x: current.x + 2 * (q.x - current.x) / 3, y: current.y + 2 * (q.y - current.y) / 3),
                                  c2: CGPoint(x: to.x + 2 * (q.x - to.x) / 3, y: to.y + 2 * (q.y - to.y) / 3)))
                current = to
            case "A":
                guard let rx = reader.number(), let ry = reader.number(), let turn = reader.number(), let big = reader.flag(), let sweep = reader.flag(),
                      let x = reader.number(), let y = reader.number() else { return out }
                let to = point(x, y)
                out += arc(from: current, rx: rx, ry: ry, degrees: turn, large: big, sweep: sweep, to: to)
                current = to
            default:
                return out
            }
            last = command
        }
        return out
    }

    /// The SVG arc, as the specification's endpoint to centre conversion, cut into curves of at most a quarter turn.
    static func arc(from a: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat, degrees: CGFloat, large: Bool, sweep: Bool, to b: CGPoint) -> [Segment] {
        var rx = abs(rx0), ry = abs(ry0)
        if a == b { return [] }
        if rx == 0 || ry == 0 { return [.line(b)] }
        let phi = degrees * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        let grow = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if grow > 1 { rx *= grow.squareRoot(); ry *= grow.squareRoot() }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let factor = (large == sweep ? -1 : 1) * max(0, numerator / denominator).squareRoot()
        let cx1 = factor * rx * y1 / ry, cy1 = -factor * ry * x1 / rx
        let cx = cosPhi * cx1 - sinPhi * cy1 + (a.x + b.x) / 2, cy = sinPhi * cx1 + cosPhi * cy1 + (a.y + b.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat) -> CGFloat { atan2(uy, ux) }
        let start = angle((x1 - cx1) / rx, (y1 - cy1) / ry)
        var sweepBy = angle((-x1 - cx1) / rx, (-y1 - cy1) / ry) - start
        if !sweep, sweepBy > 0 { sweepBy -= 2 * .pi } else if sweep, sweepBy < 0 { sweepBy += 2 * .pi }
        let pieces = max(1, Int((abs(sweepBy) / (.pi / 2) - 0.001).rounded(.up)))
        let step = sweepBy / CGFloat(pieces)
        let k = 4 / 3 * tan(step / 4)
        func spot(_ t: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(t) * cosPhi - ry * sin(t) * sinPhi, y: cy + rx * cos(t) * sinPhi + ry * sin(t) * cosPhi)
        }
        func slope(_ t: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cosPhi - ry * cos(t) * sinPhi, y: -rx * sin(t) * sinPhi + ry * cos(t) * cosPhi)
        }
        var out: [Segment] = []
        for i in 0..<pieces {
            let t0 = start + step * CGFloat(i), t1 = t0 + step
            let p0 = spot(t0), p1 = i == pieces - 1 ? b : spot(t1)
            let s0 = slope(t0), s1 = slope(t1)
            out.append(.curve(to: p1, c1: CGPoint(x: p0.x + k * s0.x, y: p0.y + k * s0.y), c2: CGPoint(x: p1.x - k * s1.x, y: p1.y - k * s1.y)))
        }
        return out
    }

    /// Walks the characters of the path data.
    private struct Reader {
        let chars: [Unicode.Scalar]
        var at = 0

        init(_ chars: [Unicode.Scalar]) { self.chars = chars }

        var done: Bool { at >= chars.count }

        mutating func skipSeparators() {
            while at < chars.count, chars[at] == " " || chars[at] == "," || chars[at] == "\n" || chars[at] == "\t" { at += 1 }
        }

        mutating func letter() -> Character? {
            guard at < chars.count, chars[at].properties.isAlphabetic else { return nil }
            defer { at += 1 }
            return Character(chars[at])
        }

        /// An arc's flag is one digit and may touch the next number, as in `a2 2 0 011 1`.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard at < chars.count, chars[at] == "0" || chars[at] == "1" else { return nil }
            defer { at += 1 }
            return chars[at] == "1"
        }

        /// A number may start with a sign, hold one point, and run straight into the next, as in `1.69.9` (1.69 then .9) and `-.586`.
        mutating func number() -> CGFloat? {
            skipSeparators()
            let begin = at
            var seenPoint = false, seenDigit = false
            if at < chars.count, chars[at] == "-" || chars[at] == "+" { at += 1 }
            while at < chars.count {
                let c = chars[at]
                if c.value >= 48 && c.value <= 57 { seenDigit = true; at += 1 } else if c == ".", !seenPoint { seenPoint = true; at += 1 } else { break }
            }
            if seenDigit, at < chars.count, chars[at] == "e" || chars[at] == "E" {
                at += 1
                if at < chars.count, chars[at] == "-" || chars[at] == "+" { at += 1 }
                while at < chars.count, chars[at].value >= 48 && chars[at].value <= 57 { at += 1 }
            }
            guard seenDigit, let value = Double(String(String.UnicodeScalarView(chars[begin..<at]))) else { at = begin; return nil }
            return CGFloat(value)
        }
    }
}
