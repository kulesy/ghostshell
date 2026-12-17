import CoreGraphics
import Foundation
import GhostShellKit
import Observation

/// The page's projects rail. From 56rem up it is a column beside the list and its open state is kept. Narrower it is a sheet that starts shut each time.
/// The app holds one, so the header, the window and the menu bar command all reach the same state.
@Observable @MainActor
final class ProjectsRail {
    /// The page's `min-width: 56rem` media query, which measures a rem at 16pt whatever the root size is.
    static let wideFrom: CGFloat = 896
    static let dockedKey = "sidebar.projectsDocked"

    /// Whether the docked rail is open. Kept, and closed by default.
    var docked: Bool { didSet { defaults.set(docked, forKey: Self.dockedKey) } }
    /// Whether the sheet is open. Never kept.
    private(set) var sheet = false
    /// Whether the window is wide enough to dock the rail. The phone has no such width.
    private(set) var wide = ProjectsRail.isWide(960)
    /// Whether the focus is in the rail, which says if the button that opens it takes the focus back when it closes. The sheet always holds it.
    @ObservationIgnored var holdsFocus = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        docked = defaults.bool(forKey: Self.dockedKey)
    }

    /// The rail is on screen, docked or as the sheet.
    var open: Bool { wide ? docked : sheet }

    func toggle() {
        if wide { docked.toggle() } else { sheet.toggle() }
    }

    /// Opens whichever form the window has, so a field that needs the rail can show.
    func reveal() {
        if wide { docked = true } else { sheet = true }
    }

    /// A pick closes the sheet and leaves the docked rail open.
    func closeSheet() { sheet = false }

    func fit(width: CGFloat) {
        wide = Self.isWide(width)
        if wide { sheet = false }
    }

    static func isWide(_ width: CGFloat) -> Bool {
        #if os(macOS)
        width >= wideFrom
        #else
        false
        #endif
    }

    /// The docked rail's `width: 14rem`.
    static func dockWidth(rem: CGFloat) -> CGFloat { 14 * rem }

    /// The sheet's width. The page's `--sidebar-width` is 18rem, held to the window. The phone keeps its own wider sheet.
    static func sheetWidth(window: CGFloat, rem: CGFloat) -> CGFloat {
        #if os(macOS)
        min(18 * rem, window)
        #else
        min(0.85 * window, 360)
        #endif
    }

    /// The dot on the toggle. The page shows it only while the rail is closed, and only for a chat in another view that waits on the person.
    /// The phone's header also shows a working chat, which its ledger records as a gap.
    static func dot(_ others: ViewLamp?, open: Bool) -> ViewLamp? {
        guard !open, let others else { return nil }
        #if os(macOS)
        return others == .waiting ? others : nil
        #else
        return others
        #endif
    }

    /// What a key does in the rail's walk.
    enum Step { case up, down, first, last }

    /// The stop an arrow, Home or End reaches, with no wrap. With no stop focused, up and down land on the current view, as the page's walk does.
    static func stop(_ step: Step, focused: Int?, current: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let focused else { return step == .up || step == .down ? current : nil }
        let to: Int
        switch step {
        case .up: to = focused - 1
        case .down: to = focused + 1
        case .first: to = 0
        case .last: to = count - 1
        }
        return to >= 0 && to < count ? to : nil
    }
}
