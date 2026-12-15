import Foundation

/// How long the page's toast stays (`public/ui/toast.js:19`, `:60`): 6 seconds, 10 with an action, and the time left stops running while the note is held.
public struct ToastTime: Equatable, Sendable {
    public private(set) var left: TimeInterval
    private var began: Date?

    /// Starts held, so the caller says when the clock runs.
    public init(hasAction: Bool) { left = hasAction ? 10 : 6 }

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
