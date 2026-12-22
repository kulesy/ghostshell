import GhostShellKit
import SwiftUI

/// What the list says when the view has nothing to show.
struct EmptyNotice: View {
    @Environment(OrganiseModel.self) private var organise
    let noGroups: Bool
    var searching = false
    /// True under a project's sections, where the list already insets the row.
    var inRow = false

    #if os(macOS)
    private static let newKey = "\u{2318}"
    #else
    private static let newKey = "^"
    #endif

    var body: some View {
        let touch = GhostMetrics.current.touch
        EmptyList(title: noGroups ? "No groups yet" : "No sessions found", icon: noGroups ? .folderPlus : .messageSquarePlus,
                  text: noGroups ? "Make one with New group, or move one here from a group's menu in Home."
                      : searching ? "Nothing matches that search." : (touch ? "Tap + to start one." : "Press \(Self.newKey)N to start one."),
                  actionTitle: noGroups ? "New group" : nil, action: noGroups ? { organise.newGroup() } : nil, inRow: inRow)
    }
}

/// The shortcut in "Press ⌘N to start one." sits in a muted chip on the Mac, as the page's kbd does.
private extension EmptyList {
    @ViewBuilder static func line(_ text: String) -> some View {
        #if os(macOS)
        if let keys = text.range(of: "\u{2318}N"), text.hasPrefix("Press ") {
            HStack(spacing: 4) {
                Text("Press")
                // Held to the text's own height, as the page's line is no taller for its chip.
                KeyChip("\u{2318}N").frame(height: 14)
                Text(String(text[keys.upperBound...]).trimmingCharacters(in: .whitespaces))
            }
        } else { Text(text) }
        #else
        Text(text)
        #endif
    }
}

/// The page's `text-wrap: balance`: the narrowest width that keeps the text on as many lines.
private struct BalancedWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        func size(_ width: CGFloat?) -> CGSize { text.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        let full = size(proposal.width)
        guard let offered = proposal.width, offered > 0, offered.isFinite else { return full }
        var narrow: CGFloat = 0, wide = full.width
        while wide - narrow > 1 {
            let middle = (narrow + wide) / 2
            if size(middle).height > full.height { narrow = middle } else { wide = middle }
        }
        return CGSize(width: wide, height: full.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The page's empty list: a dashed box that fills the list, a muted square holding the new-chat icon in the foreground colour, a title and a line under it.
struct EmptyList: View {
    let title: String
    var icon = PageIconShape.messageSquarePlus
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
    var inRow = false

    /// What the page's `rem` sizes come to, as read at 16pt.
    private let k = GhostMetrics.current.scale

    var body: some View {
        VStack(spacing: 16 * k) {
            PageIcon(icon, size: 24 * k).foregroundStyle(Color.ghost.foreground)
                .frame(width: 40 * k, height: 40 * k)
                .background(Color.ghost.muted, in: GhostCorner(GhostMetrics.current.lg))
                .accessibilityHidden(true)
            VStack(spacing: 8 * k) {
                Text(title).font(.geist(18 * k, weight: .medium, relativeTo: .title3)).tracking(-0.45 * k).ghostLeading(18 * k, 28 / 18).foregroundStyle(Color.ghost.sidebarForeground)
                BalancedWidth { Self.line(text) }.font(.geist(14 * k, relativeTo: .callout)).ghostLeading(14 * k, 1.625).foregroundStyle(Color.ghost.sidebarMuted).multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.ghost(.outline, size: .compact, holdsLayout: true)).padding(.top, 8 * k)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24 * k + 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(GhostCorner(GhostMetrics.current.lg).strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .padding(.vertical, 8 * k)
        .padding(.leading, inRow ? 0 : 8 * k)
        .padding(.trailing, inRow && !GhostMetrics.current.touch ? 0 : 8 * k)
        .background(Color.ghost.sidebar)
        .accessibilityElement(children: action == nil ? .combine : .contain)
    }
}

/// The content's own height or `least`, whichever is more. A frame with a `minHeight` can't do this, because it lets taller content spill out of both ends.
struct FillHeight: Layout {
    let least: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let own = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: own.width, height: max(own.height, least))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
