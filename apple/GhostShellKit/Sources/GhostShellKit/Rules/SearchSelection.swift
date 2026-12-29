import Foundation

// NOTE: [15 Dec 2026] EK - This file ports public/ui/selection.js, which the page's search dialog (public/ui/spotlight.js) reads.
// A change to a rule in one needs the same change in the other.

/// Which result the search has selected, held as the key of the result and the position it was at, so results that come and go around it
/// do not move the selection onto another result.
public struct SearchHold: Equatable, Sendable {
    public var key: String?
    public var at: Int

    public init(key: String? = nil, at: Int = 0) {
        self.key = key
        self.at = at
    }

    /// A selection with no key yet is whatever result is at its position, which starts as the first.
    public static let first = SearchHold()

    /// The selection on the result at position `at`.
    public static func at(_ keys: [String], _ at: Int) -> SearchHold {
        SearchHold(key: keys.indices.contains(at) ? keys[at] : nil, at: at)
    }

    /// The position selected in `keys`: where the held key is, or the position it was last at when it is gone, kept inside the list.
    public func selected(in keys: [String]) -> Int {
        let last = max(keys.count - 1, 0)
        if key == nil || (keys.indices.contains(at) && keys[at] == key) { return min(at, last) }
        guard let found = keys.firstIndex(of: key!) else { return min(at, last) }
        return found
    }

    /// The hold once the results have changed, on what is now selected, so a result that goes is missed from where it last was.
    public func settled(in keys: [String]) -> SearchHold {
        key == nil ? self : .at(keys, selected(in: keys))
    }

    /// The selection one step on from position `at`, stopping at either end of the list.
    public static func step(_ keys: [String], from at: Int, by: Int) -> SearchHold {
        .at(keys, max(0, min(at + by, keys.count - 1)))
    }

    /// The selection once the result at position `at` is taken out: the one after it, or the one before it when it was the last.
    public static func beside(_ keys: [String], _ at: Int) -> SearchHold {
        if at + 1 < keys.count { return SearchHold(key: keys[at + 1], at: at) }
        return at > 0 ? SearchHold(key: keys[at - 1], at: at - 1) : .first
    }
}
