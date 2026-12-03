import GhostShellKit
import SwiftUI

/// A fold control on a row: an open chevron, with its words for the tooltip and VoiceOver.
struct RowFold {
    var open: Bool
    var label: String
    var toggle: () -> Void
}

/// A session in the list as the page draws it: the title, with a muted line under it where the page shows one, the status dot and a menu button at the
/// right, and a fold chevron when it has sessions nested under it. A nested row sits 19pt in, with a thin line back to its parent.
struct SidebarSessionRow: View {
    @Environment(SidebarState.self) private var state
    @Environment(AppModel.self) private var app
    @State private var hovered = false
    let row: SessionRow
    let title: String
    let dot: SessionDot?
    var fold: RowFold?
    var nested = false
    var last = false
    var startsUnder = false
    private let metrics = GhostMetrics.current

    var body: some View {
        let name = title.isEmpty ? "Untitled" : title
        let line = SidebarOutline.tooltip(row, title: title)
        let picked = state.selection.contains(row.id)
        // The page's rows have 2pt between them. The gap is inside the row so the nest line runs through it.
        HStack(spacing: 0) {
            if nested { NestLine(last: last).stroke(Color.ghost.sidebarBorder, lineWidth: 1).frame(width: 19) }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.geist(metrics.rowFont, relativeTo: .body)).foregroundStyle(metrics.touch || hovered || picked ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted).lineLimit(1)
                    if metrics.touch, !line.isEmpty { Text(line).font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.sidebarMuted).lineLimit(1) }
                }
                .padding(.leading, 6)
                Spacer(minLength: 4)
                if let start = row.turnStart { TurnTimer(start: start) }
                #if os(iOS)
                if startsUnder, !state.editing {
                    Button { app.navigator.show { NewSessionScreen(parent: row.id) } } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 15)).foregroundStyle(Color.ghost.sidebarMuted)
                            .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("New session under \(name)")
                }
                #endif
                if let fold { FoldButton(fold: fold) }
                StatusDot(dot: dot)
                if metrics.touch || hovered || picked { RowMore(row: row, name: name) } else if !metrics.touch { Color.clear.frame(width: metrics.button.width, height: metrics.button.height) }
            }
            .padding(.vertical, 2)
        }
        .frame(minHeight: metrics.row)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(line)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// How long the open turn has run, counted on this device's clock and redrawn each second.
struct TurnTimer: View {
    let start: Date

    var body: some View {
        EverySecond { now in
            Text(SidebarOutline.duration(ms: now.timeIntervalSince(start) * 1000)).font(.geistMono(11, relativeTo: .caption2)).foregroundStyle(Color.ghost.sidebarMuted)
        }
    }
}

/// The corner that ties a nested row to its parent. Rows touch, so the vertical runs on through every child but the last, which turns toward its text.
private struct NestLine: Shape {
    let last: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let x = rect.minX + 9.5, mid = rect.midY, radius: CGFloat = 4
        path.move(to: CGPoint(x: x, y: rect.minY))
        if last {
            path.addLine(to: CGPoint(x: x, y: mid - radius))
            path.addQuadCurve(to: CGPoint(x: x + radius, y: mid), control: CGPoint(x: x, y: mid))
            path.addLine(to: CGPoint(x: rect.maxX, y: mid))
        } else {
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: x, y: mid))
            path.addLine(to: CGPoint(x: rect.maxX, y: mid))
        }
        return path
    }
}

/// The row's ⋯ button. It holds the same items as the row's right-click or long press.
private struct RowMore: View {
    @Environment(SidebarState.self) private var state
    let row: SessionRow
    let name: String

    var body: some View {
        Menu {
            SessionRowMenuSlot(row: row)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted).frame(width: GhostMetrics.current.button.width, height: GhostMetrics.current.button.height).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(MenuOpenStyle { state.menuRow = $0 ? row.id : (state.menuRow == row.id ? nil : state.menuRow) })
        .accessibilityLabel("Actions for \(name)")
    }
}

/// A menu button stays pressed while its menu is up, which tells the list to draw the row as chosen.
private struct MenuOpenStyle: ButtonStyle {
    let open: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, now in open(now) }
    }
}

struct FoldButton: View {
    let fold: RowFold

    var body: some View {
        Button(action: fold.toggle) {
            Image(systemName: "chevron.right").rotationEffect(.degrees(fold.open ? 90 : 0)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
                .frame(width: GhostMetrics.current.button.width, height: GhostMetrics.current.button.height).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(fold.label)
        .accessibilityLabel(fold.label)
        .accessibilityValue(fold.open ? "Expanded" : "Collapsed")
    }
}
