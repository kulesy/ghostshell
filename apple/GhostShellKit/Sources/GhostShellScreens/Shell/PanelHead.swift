import SwiftUI

/// A tab in a panel's head: the page's `.panel-tab`.
struct PanelTab: Identifiable, Equatable {
    let id: String
    let label: String
    let symbol: String

    static let terminal = PanelTab(id: "terminal", label: "Terminal", symbol: "terminal")
}

/// The page's panel head, `.panel-head` in `public/app.css`: the tabs on the left, then the panel's own buttons and Close on the right.
/// A phone draws it over the chat's own header, so it is the only head on screen while a panel is open.
struct PanelHead<Tools: View>: View {
    let tabs: [PanelTab]
    let selected: String
    let close: () -> Void
    @ViewBuilder var tools: Tools

    private let rem = GhostMetrics.current.rem

    var body: some View {
        HStack(spacing: 0.25 * rem) {
            HStack(spacing: 0.25 * rem) { ForEach(tabs) { tab in chip(tab) } }
            Spacer(minLength: 0)
            tools
            PanelHeadButton(label: "Close panel", symbol: "xmark", action: close)
        }
        .padding(EdgeInsets(top: 0.25 * rem, leading: 0.75 * rem, bottom: 0.25 * rem, trailing: Self.trailing))
        .frame(minHeight: 3.375 * rem)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
    }

    /// The page's 0.5rem, less what a phone's 44pt button holds beyond its 32pt icon, so the close icon sits where the page's does.
    private static var trailing: CGFloat {
        #if os(iOS)
        0.5 * GhostMetrics.current.rem - (44 - 2 * GhostMetrics.current.rem) / 2
        #else
        0.5 * GhostMetrics.current.rem
        #endif
    }

    private func chip(_ tab: PanelTab) -> some View {
        let on = tab.id == selected
        return HStack(spacing: 0.375 * rem) {
            Image(systemName: tab.symbol).font(.system(size: rem))
            Text(tab.label)
        }
        .font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(on ? Color.ghost.foreground : Color.ghost.mutedForeground)
        .padding(.horizontal, 0.625 * rem).frame(height: (GhostMetrics.current.touch ? 2.75 : 2) * rem)
        .background(on ? Color.ghost.muted : .clear, in: GhostCorner(GhostMetrics.current.md))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// An icon button in a panel's head: the page's ghost `icon-sm` button, which is 44pt to hit on a phone and dims when it is off.
struct PanelHeadButton: View {
    let label: String
    let symbol: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let side = 2 * GhostMetrics.current.rem
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: GhostMetrics.current.rem)).frame(width: side, height: side).phoneIconTouch()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Color.ghost.foreground).opacity(enabled ? 1 : 0.5).help(label).accessibilityLabel(label)
    }
}
