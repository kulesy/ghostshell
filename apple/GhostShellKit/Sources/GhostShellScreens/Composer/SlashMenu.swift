import GhostShellKit
import SwiftUI

/// The `/` list above the box. The arrows and Enter are the text box's, so only the pointer is handled here.
struct SlashMenu: View {
    let model: ComposerModel
    /// How tall the list may grow before it scrolls.
    var limit: CGFloat = 248
    @State private var pointer: CGPoint?
    @State private var byPointer = false

    private static let rem = GhostMetrics.current.rem

    /// One line of name and description on the Mac. A touch row puts the description on a line of its own, as the page does at phone width.
    static func rowHeight(of command: SlashCommand) -> CGFloat {
        guard GhostMetrics.current.touch else { return 2 * rem }
        return (command.description.isEmpty ? 2.75 : 3) * rem
    }

    /// The page's height: the rows, 0.25rem above and below them, and the border.
    static func height(for commands: [SlashCommand], limit: CGFloat) -> CGFloat {
        min(commands.reduce(0) { $0 + rowHeight(of: $1) } + 0.5 * rem, limit) + 2
    }

    /// The page's empty line is 20 tall inside 24 of padding, and the error adds its reason on a second line.
    static func height(of model: ComposerModel, limit: CGFloat = 248) -> CGFloat {
        model.commands == nil ? (model.commandsError == nil ? 68 : 88) : height(for: model.matches, limit: limit)
    }

    @ViewBuilder var body: some View {
        if model.commands == nil { notice } else { list }
    }

    private var notice: some View {
        let rem = GhostMetrics.current.rem
        return VStack(spacing: 0) {
            if let error = model.commandsError {
                Text("Could not load the commands.")
                Text(verbatim: error).foregroundStyle(Color.ghost.mutedForeground)
            } else {
                Text("Loading commands")
            }
        }
        .font(.geist(0.875 * rem)).foregroundStyle(Color.ghost.foreground).multilineTextAlignment(.center)
        .padding(.horizontal, rem).frame(maxWidth: .infinity).frame(height: Self.height(of: model))
        .modifier(SlashPanel())
    }

    private var list: some View {
        let matches = model.matches
        let at = model.highlighted
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.offset) { n, command in
                        Button { model.choose(command); model.requestFocus() } label: { SlashRow(command: command, selected: n == at) }
                            .buttonStyle(.plain)
                            .id(n)
                            .onContinuousHover(coordinateSpace: .global) { if case .active(let at) = $0 { moved(to: at, over: n) } }
                    }
                }
                .padding(.horizontal, 0.5 * Self.rem).padding(.vertical, 0.25 * Self.rem)
            }
            .onChange(of: at) { _, now in
                if now >= 0, !byPointer { proxy.scrollTo(now) }
                byPointer = false
            }
        }
        .padding(1)
        .frame(height: Self.height(for: matches, limit: limit))
        .modifier(SlashPanel())
    }

    /// The pointer chooses the row it moves over. A list that opens under a still pointer keeps the first row.
    private func moved(to point: CGPoint, over n: Int) {
        defer { pointer = point }
        guard let pointer, pointer != point, n != model.highlighted else { return }
        byPointer = true
        model.highlight(n)
    }
}

/// The page's `.slash-menu` panel.
private struct SlashPanel: ViewModifier {
    func body(content: Content) -> some View {
        let shape = GhostCorner(GhostMetrics.current.md)
        content
            .background { shape.fill(Color.ghost.popover).shadow(color: .black.opacity(0.1), radius: 3, y: 4) }
            .overlay(shape.strokeBorder(Color.ghost.border, lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Commands")
    }
}

private struct SlashRow: View {
    let command: SlashCommand
    let selected: Bool

    private let rem = GhostMetrics.current.rem

    var body: some View {
        let shape = GhostCorner(GhostMetrics.current.sm)
        let name = Text(verbatim: "/\(command.name)").font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
        let about = Text(verbatim: command.description).font(.geist(0.75 * rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1).truncationMode(.tail)
        Group {
            if GhostMetrics.current.touch {
                VStack(alignment: .leading, spacing: 0) {
                    name.frame(height: 1.25 * rem)
                    if !command.description.isEmpty { about.frame(height: rem) }
                }
            } else {
                HStack(spacing: 0.5 * rem) {
                    name.layoutPriority(1)
                    about
                }
            }
        }
        .padding(.horizontal, 0.5 * rem)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: SlashMenu.rowHeight(of: command))
        .background(selected ? Color.ghost.accent : .clear, in: shape)
        .overlay { if selected { shape.strokeBorder(Color.ghost.sidebarForeground.opacity(0.16), lineWidth: 1) } }
        .contentShape(Rectangle())
        .accessibilityLabel("/\(command.name) \(command.description)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
