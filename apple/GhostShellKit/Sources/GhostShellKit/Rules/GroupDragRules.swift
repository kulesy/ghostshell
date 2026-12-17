import Foundation

/// Where a carried group or project would land: on a side of another one.
public struct DragSlot: Hashable, Sendable {
    public var side: OrderSide
    public var beside: String
    public init(side: OrderSide, beside: String) { (self.side, self.beside) = (side, beside) }
}

/// A place a carried group can move to: Home, or a project.
public struct ViewTarget: Hashable, Sendable, Identifiable {
    public var project: String?
    public var label: String
    /// The project id, and empty for Home, as the page names it.
    public var id: String { project ?? "" }
}

/// What dragging a group's heading or a project can do, ported from the page's `group-drag-rules.js`.
public enum GroupDragRules {
    /// Home and every project except the view the group is in.
    public static func viewTargets(_ projects: [SessionProject], view: String?) -> [ViewTarget] {
        (view == nil ? [] : [ViewTarget(project: nil, label: "Home")]) + projects.filter { $0.id != view }.map { ViewTarget(project: $0.id, label: $0.name) }
    }

    /// Whether a heading is a handle: when the group can be ordered among others, or moved to another view.
    public static func canGrab(edits: Bool, count: Int, targets: Int) -> Bool { (edits && count > 1) || targets > 0 }

    /// The group lands after the others whose heading middle is above the pointer, so an open group's rows count as below its heading. The pointer
    /// counts only inside the area. Returns nil when there is no place or it is where the group is.
    public static func slot(order: [String], carried: String, mids: [String: Double], area: (left: Double, right: Double, top: Double, bottom: Double)?, at: (x: Double, y: Double)) -> DragSlot? {
        let others = order.filter { $0 != carried }
        guard let area, !others.isEmpty, at.x >= area.left, at.x <= area.right, at.y >= area.top, at.y <= area.bottom else { return nil }
        let index = others.filter { (mids[$0] ?? .infinity) < at.y }.count
        guard index != order.firstIndex(of: carried) else { return nil }
        return index < others.count ? DragSlot(side: .before, beside: others[index]) : DragSlot(side: .after, beside: others[others.count - 1])
    }

    /// The slot for a pointer over `hovered`, which is all a list row knows of where the pointer is: `below` is true over its rows or the lower half of its
    /// heading. The others before it are set above the pointer and the ones after it below, so the page's rule above gives the answer.
    public static func slot(order: [String], carried: String, over hovered: String, below: Bool) -> DragSlot? {
        guard let at = order.firstIndex(of: hovered) else { return nil }
        let mids = Dictionary(uniqueKeysWithValues: order.enumerated().map { n, id in (id, n < at || (n == at && below) ? -1.0 : 1.0) })
        return slot(order: order, carried: carried, mids: mids, area: (0, 1, -1, 1), at: (0.5, 0))
    }
}
