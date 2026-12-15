import GhostShellKit
import SwiftUI

extension GhostPalette {
    /// The page's `--ready`, `--socket` and `--eye`, for the status dots.
    var ready: Color { Color(light: .init(0.577, 0.149, 260), dark: .init(0.65, 0.15, 260)) }
    var socket: Color { Color(light: .init(0.25), dark: .init(0.15)) }
    var eye: Color { Color(light: .init(0.99), dark: .init(0.99)) }
    /// A row's second line and a heading's count: the sidebar's text at 70%.
    var sidebarMuted: Color { sidebarForeground.opacity(0.7) }
    /// The page's fill of a picked row: the sidebar with 17% of its text's colour, or 20% in the dark.
    var sidebarPicked: Color { Color(light: .init(0.818), dark: .init(0.331)) }
}

/// The page's status dot: a white eye in a dark socket while it works, the warning colour in the socket while it waits for you, a blue dot for unread
/// and a warning triangle for a failure.
struct StatusDot: View {
    let dot: SessionDot?
    private let size = GhostMetrics.current.dot

    var body: some View {
        Group {
            switch dot {
            case .running?: lamp(Color.ghost.eye, glow: 0.35)
            case .awaiting?: lamp(Color.ghost.warning, glow: 0.6)
            case .ready?: Circle().fill(Color.ghost.ready).frame(width: size, height: size)
            case .error?: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size + 3)).foregroundStyle(Color.ghost.warningForeground)
            default: Color.clear
            }
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    /// The page's `.row-dot`: a core over the first 58% of the radius, the socket beyond it, and a faint ring. `glow` is the shadow's blur in rem, twice SwiftUI's radius.
    private func lamp(_ core: Color, glow: CGFloat) -> some View {
        Circle().fill(Color.ghost.socket)
            .overlay(Circle().fill(core).frame(width: size * 0.58, height: size * 0.58))
            .overlay(Circle().strokeBorder(Color.ghost.foreground.opacity(0.16), lineWidth: 1).padding(-1))
            .shadow(color: core.opacity(0.45), radius: glow * GhostMetrics.current.rem / 2)
            .frame(width: size, height: size)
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
        // The Mac's list adds 8pt of its own at each side, which is the page's padding.
        listRowInsets(EdgeInsets(top: 0, leading: GhostMetrics.current.touch ? 8 : 0, bottom: 0, trailing: 0))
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
