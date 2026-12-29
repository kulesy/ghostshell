import GhostShellKit
import SwiftUI

extension GhostPalette {
    /// The page's `--ready`, `--socket` and `--eye`, for the status dots and the mark.
    var ready: Color { Color(light: .init(0.577, 0.149, 260), dark: .init(0.65, 0.15, 260)) }
    var socket: Color { Color(light: .init(0.25), dark: .init(0.15)) }
    var eye: Color { Color(light: .init(0.99), dark: .init(0.99)) }
    /// The page's `--eye-glow`, the running dot's glow: the darker eye ink in light, so it shows on the pale sidebar.
    var eyeGlow: Color { Color(light: .init(0.45), dark: .init(0.99)) }
    /// The page's `--core`, the light inside the mark while its plates are open, and the shadow under the empty pane's mark.
    var core: Color { Color(light: .init(0.25, alpha: 0.1), dark: .init(0.955, alpha: 0.42)) }
    var emblemShadow: Color { Color(light: .init(0.215, alpha: 0.15), dark: .init(0, alpha: 0.35)) }
    /// A row's second line and a heading's count: the sidebar's text at 70%.
    var sidebarMuted: Color { sidebarForeground.opacity(0.7) }
    /// The page's fill of a picked row: the sidebar with 17% of its text's colour, or 20% in the dark.
    var sidebarPicked: Color { Color(light: .init(0.818), dark: .init(0.331)) }
}

/// The page's status dot: a white eye in a dark socket while it works, the warning colour in the socket while it waits for you, a blue dot for unread
/// and a warning triangle for a failure.
struct StatusDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dot: SessionDot?
    private let size = GhostMetrics.current.dot

    var body: some View {
        Group {
            switch dot {
            case .running?:
                // Still under Reduce Motion and in scripted runs, where an endless animation keeps the app from going idle (https://github.com/kulesy/ghostshell/issues/148).
                if reduceMotion || LiveMotion.still { lamp(Color.ghost.eye, glow: Color.ghost.eyeGlow, blur: 0.35, strength: 0.45) } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { now in
                        let breath = Self.breath(at: now.date.timeIntervalSinceReferenceDate)
                        lamp(Color.ghost.eye, glow: Color.ghost.eyeGlow, blur: breath.blur, strength: breath.strength)
                    }
                }
            case .awaiting?: lamp(Color.ghost.warning, glow: Color.ghost.warning, blur: 0.6, strength: 0.45)
            case .ready?: Circle().fill(Color.ghost.ready).frame(width: size, height: size)
            case .error?: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size + 3)).foregroundStyle(Color.ghost.warningForeground)
            default: Color.clear
            }
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    /// The page's `.row-dot`: a core over the first 58% of the radius, the socket beyond it, and a faint ring. `blur` is the shadow's in rem, twice SwiftUI's radius.
    private func lamp(_ core: Color, glow: Color, blur: CGFloat, strength: Double) -> some View {
        Circle().fill(Color.ghost.socket)
            .overlay(Circle().fill(core).frame(width: size * 0.58, height: size * 0.58))
            .overlay(Circle().strokeBorder(Color.ghost.foreground.opacity(0.16), lineWidth: 1).padding(-1))
            .shadow(color: glow.opacity(strength), radius: blur * GhostMetrics.current.rem / 2)
            .frame(width: size, height: size)
    }

    /// The running dot's glow this many seconds in, from the page's `lamp-breathe`: 0.125rem at 20% out to 0.5rem at 60% and back every 1.8 seconds.
    static func breath(at seconds: Double) -> (blur: CGFloat, strength: Double) {
        let ease = UnitCurve.bezier(startControlPoint: .init(x: 0.42, y: 0), endControlPoint: .init(x: 0.58, y: 1))
        let half = seconds.truncatingRemainder(dividingBy: 1.8) / 0.9
        let out = half < 1 ? ease.value(at: half) : 1 - ease.value(at: half - 1)
        return (0.125 + 0.375 * out, 0.2 + 0.4 * out)
    }

    private var label: String {
        switch dot {
        case .awaiting?: "Waiting for you"
        case .error?: "Failed"
        case .ready?: "Unread"
        case .running?: "Working"
        default: ""
        }
    }
}

extension View {
    /// Hides a control that the page draws only on hover. At zero opacity SwiftUI also drops it from accessibility, and the page's stays reachable.
    func drawn(_ drawn: Bool) -> some View { opacity(drawn ? 1 : 0.011) }

    /// A session or heading drawn as a plain row of the sidebar: no card, no separator and the sidebar's own background.
    func sidebarListRow(picked: Bool = false, ringed: Bool = false) -> some View {
        // The Mac's list adds 8pt of its own before a row and 9pt after it, so a pointer's row reaches 1pt further to end 8pt in, as the page's do.
        padding(.trailing, GhostMetrics.current.touch ? 0 : -1)
            .listRowInsets(EdgeInsets(top: 0, leading: GhostMetrics.current.touch ? 8 : 0, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(ZStack {
                Color.ghost.sidebar
                // A finger's chosen row fills the width. A pointer's is a box, which `sidebarBox` draws with its ring.
                if GhostMetrics.current.touch {
                    if picked { Color.ghost.sidebarAccent }
                    if ringed { Rectangle().strokeBorder(picked ? Color.ghost.sidebarForeground : Color.ghost.sidebarRing, lineWidth: 2) }
                }
            })
    }

    /// The page's box behind a row or heading: filled while it is hovered or open, darker while it is picked, and ringed while the keys are on it.
    /// The open row has a thin ring the rest of the time. It shows for a pointer only.
    @ViewBuilder func sidebarBox(_ lit: Bool, open: Bool = false, picked: Bool = false, ringed: Bool = false) -> some View {
        if GhostMetrics.current.touch { self } else {
            let shape = GhostCorner(GhostMetrics.current.md)
            background(picked ? Color.ghost.sidebarPicked : lit ? Color.ghost.sidebarAccent : .clear, in: shape)
                .overlay {
                    if ringed { shape.strokeBorder(picked ? Color.ghost.sidebarForeground : Color.ghost.sidebarRing, lineWidth: 2).allowsHitTesting(false) }
                    else if open { shape.strokeBorder(Color.ghost.sidebarForeground.opacity(0.16), lineWidth: 1).allowsHitTesting(false) }
                }
        }
    }

    /// An icon button's square: 44pt for a finger and the page's smaller one for a pointer.
    func sidebarIconTouch() -> some View {
        frame(minWidth: GhostMetrics.current.target, minHeight: GhostMetrics.current.target).contentShape(Rectangle())
    }

    /// The Mac's Projects button, filled while the rail is open, as the page's ghost button is when expanded.
    func sidebarToggle(open: Bool) -> some View {
        foregroundStyle(open ? Color.ghost.accentForeground : Color.ghost.sidebarForeground)
            .sidebarIconTouch()
            // The page's `icon-sm` is 2rem wide, which puts the glyph 14.5pt from the edge.
            .frame(width: 2 * GhostMetrics.current.rem)
            .background {
                if open { GhostShape(GhostRadius.md).fill(Color.ghost.accent).frame(width: 2 * GhostMetrics.current.rem, height: 2 * GhostMetrics.current.rem) }
            }
    }

    /// The page's list meets its header and footer with no blur. macOS 26 blurs and tints a scroll view's edge under a bar, which the iPhone keeps.
    @ViewBuilder func flatScrollEdges() -> some View {
        #if os(macOS)
        if #available(macOS 26, *) { scrollEdgeEffectHidden(true, for: .all) } else { self }
        #else
        self
        #endif
    }

    /// Escape on a Mac. A phone has no such key.
    func onEscape(_ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        onExitCommand(perform: action)
        #else
        self
        #endif
    }
}
