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
                Text("\u{2318}N").font(.geist(11, weight: .medium)).padding(.horizontal, 4).frame(minHeight: 18)
                    .background(Color.ghost.muted, in: GhostShape(GhostRadius.sm))
                Text(String(text[keys.upperBound...]).trimmingCharacters(in: .whitespaces))
            }
        } else { Text(text) }
        #else
        Text(text)
        #endif
    }
}

/// The page's empty list: a dashed box that fills the list, a muted square holding the 24px new-chat icon in the foreground colour, an 18px title and a 14px line under it.
struct EmptyList: View {
    let title: String
    var icon = PageIconShape.messageSquarePlus
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
    var inRow = false

    #if os(macOS)
    private static let titleWeight = Font.Weight.regular
    #else
    private static let titleWeight = Font.Weight.medium
    #endif

    /// On a phone the page's empty box puts 16 points under the icon and 24 above the button.
    private var gap: CGFloat { GhostMetrics.current.touch ? 16 : 8 }

    var body: some View {
        VStack(spacing: gap) {
            PageIcon(icon, size: 24).foregroundStyle(Color.ghost.foreground)
                .frame(width: 40, height: 40)
                .background(Color.ghost.muted, in: RoundedRectangle(cornerRadius: GhostRadius.lg))
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title).font(.geist(18, weight: Self.titleWeight, relativeTo: .title3)).foregroundStyle(Color.ghost.sidebarForeground)
                Self.line(text).font(.geist(14, relativeTo: .callout)).foregroundStyle(Color.ghost.sidebarMuted).multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.ghost(.outline, size: .compact)).padding(.top, GhostMetrics.current.touch ? 8 : 4)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: GhostRadius.lg).strokeBorder(Color.ghost.sidebarBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .padding(.vertical, 8)
        .padding(.leading, inRow ? 0 : 8)
        .padding(.trailing, inRow && !GhostMetrics.current.touch ? 0 : 8)
        .background(Color.ghost.sidebar)
        .accessibilityElement(children: action == nil ? .combine : .contain)
    }
}
