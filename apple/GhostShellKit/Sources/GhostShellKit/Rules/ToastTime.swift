import Foundation

/// How long the page's toast stays (`public/ui/toast.js:19`, `:60`): 6 seconds, 10 with an action, and the time left stops running while the note is held.
public struct ToastTime: Equatable, Sendable {
    public private(set) var left: TimeInterval
    private var began: Date?

    /// Starts held, so the caller says when the clock runs. `lasts` is the time a note sets for itself, as the page's copy notes do.
    public init(hasAction: Bool, lasts: TimeInterval? = nil) { left = lasts ?? (hasAction ? 10 : 6) }

    public var held: Bool { began == nil }

    public mutating func set(held: Bool, at now: Date) {
        if held, let began {
            left = max(0, left - now.timeIntervalSince(began))
            self.began = nil
        } else if !held, began == nil {
            began = now
        }
    }
}

/// The page's swipe on a note (`public/ui/toast.js:70-102`): the first move only picks the axis, the note then follows that axis alone,
/// right or down with the finger and a little reluctantly the other way, and it goes past 45 points or when quick (over 0.11 points a millisecond).
public struct ToastSwipe: Equatable, Sendable {
    public enum Axis: Sendable { case x, y }

    public private(set) var axis: Axis?
    public private(set) var amount: Double = 0

    public init() {}

    public mutating func move(dx: Double, dy: Double) {
        guard let axis else {
            if abs(dx) > 1 || abs(dy) > 1 { self.axis = abs(dx) > abs(dy) ? .x : .y }
            return
        }
        let delta = axis == .x ? dx : dy
        amount = delta > 0 ? delta : delta / (1.5 + abs(delta) / 20)
    }

    /// Whether letting go `elapsed` seconds after the first move takes the note away.
    public func dismisses(after elapsed: TimeInterval) -> Bool {
        amount > 0 && (amount >= 45 || amount / (elapsed * 1000) > 0.11)
    }
}
