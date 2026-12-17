import CoreGraphics
import Foundation

/// The viewer's decisions, in plain functions so a test can hold them to the page's `viewer.js`, `zoom.js` and `gallery.js`.
enum ViewerRules {
    /// The page's mouse drag threshold before a press counts as a drag.
    static let dragPx: CGFloat = 6
    /// A scale this close to fit snaps back to fit once the wheel goes quiet.
    static let settle: CGFloat = 1.05
    static let far: CGFloat = 1_000_000

    /// How far a key moves the picture, positive to the right and down, or nil when the key does not pan. Arrows move a tenth of the stage, the page keys 0.9 of its height.
    static func pan(_ key: LayerKey, stage: CGSize) -> CGSize? {
        switch key {
        case .right: CGSize(width: -stage.width / 10, height: 0)
        case .left: CGSize(width: stage.width / 10, height: 0)
        case .down: CGSize(width: 0, height: -stage.height / 10)
        case .up: CGSize(width: 0, height: stage.height / 10)
        case .pageDown: CGSize(width: 0, height: -0.9 * stage.height)
        case .pageUp: CGSize(width: 0, height: 0.9 * stage.height)
        case .end: CGSize(width: 0, height: -far)
        case .home: CGSize(width: 0, height: far)
        default: nil
        }
    }

    /// The control Tab lands on among `count` controls, from the one at `at` (-1 when none has focus), wrapping at both ends.
    static func tabTarget(count: Int, at: Int, back: Bool) -> Int {
        guard count > 0 else { return -1 }
        return at < 0 ? (back ? count - 1 : 0) : (at + (back ? count - 1 : 1)) % count
    }

    /// The thumbnail that takes focus when the viewer closes: the one it opened from, else the picture now at the place it opened from, if shown, else the shown one nearest the opening picture.
    static func nearestThumb(shown: [String], keys: [String], start: Int, opened: String) -> Int? {
        for key in [opened, keys.indices.contains(start) ? keys[start] : nil] {
            if let key, let at = shown.firstIndex(of: key) { return at }
        }
        let distance = shown.enumerated().compactMap { n, key in keys.firstIndex(of: key).map { (n, abs($0 - start)) } }
        return distance.min { $0.1 < $1.1 }?.0
    }

    /// A click closes the viewer only when it began on the dark area and did not move.
    static func closesOnClick(startedOnBackdrop: Bool, travelled: CGFloat) -> Bool { startedOnBackdrop && travelled <= dragPx }

    /// The page's wheel zoom factor for a wheel delta in pixels.
    static func wheelZoom(_ px: CGFloat) -> CGFloat { CGFloat(exp(-Double(min(50, max(-50, px))) / 100)) }

    /// A scale just above fit settles to fit.
    static func settled(_ scale: CGFloat, fit: CGFloat) -> CGFloat { scale > fit && scale < fit * settle ? fit : scale }

    enum Slot: Hashable { case file(Int), picture(Int) }

    /// A message's attachments in the page's order: every file, then every picture.
    static func slots(files: Int, pictures: Int) -> [Slot] { (0..<files).map(Slot.file) + (0..<pictures).map(Slot.picture) }

    /// The page's `.thumbs` box: as wide as its children's own contents, so a card wider than its name wraps the next child early. `natural` is each child's content width and `drawn` the width it takes in a box.
    static func thumbs(natural: [CGFloat], gap: CGFloat, limit: CGFloat, drawn: (Int, CGFloat) -> CGFloat) -> (width: CGFloat, rows: [[Int]]) {
        let width = min(limit, natural.reduce(0, +) + gap * CGFloat(max(0, natural.count - 1)))
        var rows: [[Int]] = [], used: CGFloat = 0
        for index in natural.indices {
            let own = drawn(index, width)
            // Half a point covers the rounding of text widths.
            if rows.isEmpty || used + gap + own > width + 0.5 { rows.append([index]); used = own } else { rows[rows.count - 1].append(index); used += gap + own }
        }
        return (width, rows)
    }
}
