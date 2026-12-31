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
    @Environment(OrganiseModel.self) private var organise
    @Environment(\.displayScale) private var displayScale
    @State private var hovered = false
    let row: SessionRow
    let title: String
    let dot: SessionDot?
    var fold: RowFold?
    var nested = false
    var first = false
    var last = false
    var startsUnder = false
    var note: String?
    var tip: String?
    private let metrics = GhostMetrics.current

    var body: some View {
        let name = title.isEmpty ? "Untitled session" : title
        let detail = SidebarOutline.tooltip(row, title: title)
        let line = [tip, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        // The computer is named at the row's end, so only the hover text says it in words.
        let hover = [tip, row.remote.map { "Runs on \($0.computer)" }, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        let nesting = organise.over == .nest(row.id)
        let trails = nesting || row.turnStart != nil || note?.isEmpty == false || row.remote != nil
        let current = app.navigator.selectedSessionID == row.id
        let picked = state.isPicked(row.id)
        let menuOpen = state.menuRow == row.id
        let lit = hovered || menuOpen || state.isBright(row.id, open: app.navigator.selectedSessionID)
        let quiet = picked && !metrics.touch ? Color.ghost.sidebarForeground.opacity(0.8) : Color.ghost.sidebarMuted
        let ringed = state.ring == WalkStop.key(.session, row.id)
        // The page draws a row the key ring is on as a hovered one, with its buttons in place of the dot.
        let showMore = metrics.touch || hovered || menuOpen || ringed
        // A drag hides them outright, as the page does: none is tapped mid-drag, and `drawn` leaves a ghost.
        let hidesButtons = organise.hidesRowButtons
        // The page keeps a carried row's chevron at full strength, and its nest line too unless its parent is carried.
        let faded = organise.fadedRows
        let carried = faded.contains(row.id)
        let keepsLine = carried && !(row.parent.map { faded.contains($0) } ?? false)
        // The page's rows have 2pt between them. The gap is inside the row so the nest line runs through it.
        HStack(spacing: 0) {
            if nested {
                // The page asks for half a point, which a browser draws as one whole device pixel.
                let width = metrics.touch ? 1 : 1 / displayScale
                NestLine(first: first, last: last, touch: metrics.touch, width: width)
                    .stroke(metrics.touch ? Color.ghost.sidebarBorder : Color.ghost.sidebarForeground.opacity(0.2), lineWidth: width).frame(width: 19)
                    .unfaded(keepsLine)
            }
            // A finger's buttons share 8pt of their 44, so their icons stand as close as the page's.
            HStack(spacing: metrics.touch ? -8 : metrics.gap) {
                if metrics.touch {
                    // The page's grid: the title and its timer or label on one line, and the second line under both.
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            title(name, bright: true, open: current).frame(maxWidth: .infinity, alignment: .leading)
                            mark(quiet, nesting: nesting)
                        }
                        if !line.isEmpty { Text(line).font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.sidebarMuted).lineLimit(1) }
                    }
                    .padding(.leading, metrics.inset)
                    // The text ends 8pt before the dot, or before the first icon on a parent's row.
                    .padding(.trailing, fold == nil && (!startsUnder || state.editing) ? 16 : 4)
                } else {
                    title(name, bright: lit, open: current)
                        .padding(.leading, metrics.inset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // With the buttons' gap, the page's half rem between the title and the timer or note.
                        .padding(.trailing, trails ? metrics.inset - metrics.gap : 0)
                    mark(quiet, nesting: nesting)
                }
                // The page's button on a parent's row: always on a touch screen, else with the chevron and the menu button, while the row is hovered, ringed or its menu is open.
                if startsUnder, !state.editing {
                    Button { app.navigator.startSession(NewSessionStart(parent: row.id)) } label: {
                        PageIcon(.messageSquarePlus, size: metrics.touch ? 16 : 15).foregroundStyle(Color.ghost.sidebarForeground)
                            .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("New session under \(name)")
                    .accessibilityLabel("New session under \(name)")
                    .drawn(showMore).opacity(hidesButtons ? 0 : 1)
                }
                // The page shows the chevron on a folded row, or while the row is hovered, ringed or its menu is open.
                if let fold { FoldButton(fold: fold).drawn(metrics.touch || !fold.open || showMore).unfaded(carried) }
                if metrics.touch {
                    // The page centres the dot 40pt from the screen's edge, over the button's own edge.
                    RowMore(row: row, name: name).opacity(hidesButtons ? 0 : 1)
                        .overlay { StatusDot(dot: dot).offset(x: metrics.button.width / 2 - 40).allowsHitTesting(false) }
                } else {
                    // The ⋯ button takes the status dot's place while the row is hovered or ringed, as the page does.
                    ZStack {
                        StatusDot(dot: dot).opacity(showMore ? 0 : 1)
                        if showMore { RowMore(row: row, name: name) }
                    }
                    .frame(width: metrics.button.width, height: metrics.button.height)
                }
            }
            .padding(.trailing, metrics.end)
            .padding(.vertical, metrics.touch ? 2 : 0)
            .frame(minHeight: metrics.touch ? nil : metrics.row - 2)
            .sidebarBox(lit, open: current, picked: picked, ringed: ringed)
            .padding(.vertical, metrics.touch ? 0 : 1)
        }
        .frame(minHeight: metrics.row)
        .contentShape(Rectangle())
        .onHover {
            hovered = $0
            // The pick keys read which row the pointer is on, since the list gives a click no row of its own.
            if $0 { state.hovered = row.id } else if state.hovered == row.id { state.hovered = nil }
        }
        .help(hover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.remote.map { "\(name), Runs on \($0.computer)" } ?? name)
    }

    private func title(_ name: String, bright: Bool, open: Bool) -> some View {
        Text(name).font(.geist(metrics.rowFont, relativeTo: .body).weight(open ? .medium : .regular)).foregroundStyle(bright ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted).lineLimit(1)
    }

    /// What stands beside the title: a drag's nest label, the open turn's timer, the pointer's note, or the computer the session runs on.
    @ViewBuilder private func mark(_ quiet: Color, nesting: Bool) -> some View {
        if nesting { NestHint(refused: organise.refusesNest(on: row)) }
        else if let start = row.turnStart { TurnTimer(start: start, tint: quiet) }
        else if !metrics.touch, let note, !note.isEmpty { Text(note).font(.geist(11.25, relativeTo: .caption2)).foregroundStyle(quiet).lineLimit(1) }
        else if note?.isEmpty != false, let remote = row.remote {
            // The page's `max-width: 9rem`, so a long name can't push the title out.
            Capped(width: 9 * metrics.rem) { RemoteMark(remote: remote, away: LinkedRules.isAway(row)) }
        }
    }
}

/// The computer a session runs on, with the page's icon for where the row opens: the browser, or the panel while a card waits.
private struct RemoteMark: View {
    let remote: RemoteHost
    let away: Bool

    var body: some View {
        HStack(spacing: 4) {
            PageIcon(away ? .externalLink : .laptop, size: 12)
            Text(remote.computer).font(GhostMetrics.current.touch ? .geist(11, relativeTo: .caption2) : .geist(11.25, relativeTo: .caption2)).lineLimit(1)
        }
        .foregroundStyle(Color.ghost.sidebarMuted)
    }
}

/// How long the open turn has run, counted on this device's clock and redrawn each second.
struct TurnTimer: View {
    let start: Date
    let tint: Color

    var body: some View {
        EverySecond { now in
            Text(SidebarOutline.duration(ms: now.timeIntervalSince(start) * 1000)).font(GhostMetrics.current.touch ? .geistMono(11, relativeTo: .caption2) : .geist(11.25, relativeTo: .caption2)).monospacedDigit().foregroundStyle(tint)
        }
    }
}

/// The corner that ties a nested row to its parent. Rows touch, so the vertical runs on through every child but the last, which turns toward its text.
/// For a pointer it starts a little under the parent, as the page's does, and only the last child has the line across.
private struct NestLine: Shape {
    let first: Bool
    let last: Bool
    let touch: Bool
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let x = rect.minX + (touch ? 9.5 : 11 + width / 2), mid = rect.midY - (touch ? 0 : width / 2), radius: CGFloat = touch ? 4 : 2.6
        path.move(to: CGPoint(x: x, y: rect.minY + (first && !touch ? 4.7 : 0)))
        if last {
            path.addLine(to: CGPoint(x: x, y: mid - radius))
            // The page cuts this corner straight for a pointer and rounds it for a finger.
            if touch { path.addQuadCurve(to: CGPoint(x: x + radius, y: mid), control: CGPoint(x: x, y: mid)) } else { path.addLine(to: CGPoint(x: x + radius, y: mid)) }
            path.addLine(to: CGPoint(x: rect.maxX + (touch ? 0 : 2), y: mid))
        } else {
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            if touch {
                path.move(to: CGPoint(x: x, y: mid))
                path.addLine(to: CGPoint(x: rect.maxX, y: mid))
            }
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
            MoreIcon()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Actions for \(name)")
        .buttonStyle(MenuOpenStyle { state.menuRow = $0 ? row.id : (state.menuRow == row.id ? nil : state.menuRow) })
        .accessibilityLabel("Actions for \(name)")
    }
}

/// The ⋯ of a row or heading: the page's dots for a pointer, and the iPhone's own symbol for a finger.
struct MoreIcon: View {
    /// An image and not a drawn view, which a menu's label leaves out.
    private static let dots = PageIconShape.more.image(size: 15)
    private let metrics = GhostMetrics.current

    var body: some View {
        Group {
            if metrics.touch {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
            } else {
                Self.dots.foregroundStyle(Color.ghost.sidebarForeground)
            }
        }
        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
    }
}

/// A menu button stays pressed while its menu is up, which tells the list to draw the row as chosen.
struct MenuOpenStyle: ButtonStyle {
    let open: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, now in open(now) }
    }
}

struct FoldButton: View {
    let fold: RowFold
    /// A heading with no chat is one button on the page, so its chevron is as quiet as its count.
    var muted = false
    private let metrics = GhostMetrics.current

    var body: some View {
        Button(action: fold.toggle) {
            Group {
                if metrics.touch {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
                } else {
                    PageIcon(.chevronRight, size: 15).foregroundStyle(muted ? Color.ghost.sidebarMuted : Color.ghost.sidebarForeground)
                }
            }
            .rotationEffect(.degrees(fold.open ? 90 : 0))
            .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(fold.label)
        .accessibilityLabel(fold.label)
        .accessibilityValue(fold.open ? "Expanded" : "Collapsed")
    }
}
