import GhostShellKit
import SwiftUI

/// A tab in a panel's head: the page's `.panel-tab`.
struct PanelTab: Identifiable, Equatable {
    let id: String
    let label: String
    let symbol: String
    /// The page's own icon, drawn in place of the symbol.
    var shape: PageIconShape?

    static let terminal = PanelTab(id: "terminal", label: "Terminal", symbol: "terminal", shape: .terminal)
}

/// The page's panel head, `.panel-head` in `public/app.css`: the tabs on the left, then the panel's own buttons and Close on the right.
/// A phone draws it over the chat's own header, so it is the only head on screen while a panel is open.
struct PanelHead<Tools: View>: View {
    let tabs: [PanelTab]
    let selected: String
    /// The shortcut the Close panel tip names, when the panel has a terminal tab.
    var closeKey: String?
    /// Set where a tab can be picked, as on the Mac's side panel. Left and Right move between tabs, and Home and End go to the ends.
    var select: ((String) -> Void)?
    let close: () -> Void
    @ViewBuilder var tools: Tools

    private let rem = GhostMetrics.current.rem

    var body: some View {
        HStack(spacing: 0.25 * rem) {
            tabRow
            Spacer(minLength: 0)
            tools
            PanelHeadButton(label: "Close panel", symbol: "xmark", shape: .x, key: closeKey, action: close)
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

    /// Tabs keep their whole label, and a row too wide for the panel scrolls sideways, as the page's `.panel-tabs` does.
    @ViewBuilder private var tabRow: some View {
        let row = HStack(spacing: 0.25 * rem) { ForEach(tabs) { tab in tabButton(tab) } }
            // Inside the scroll view, which takes Home and End for itself.
            .onKeyPress(.leftArrow) { move(.left) }
            .onKeyPress(.rightArrow) { move(.right) }
            .onKeyPress(.home) { move(.home) }
            .onKeyPress(.end) { move(.end) }
        if select == nil { row } else {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) { row.fixedSize() }
                    .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal).fixedSize(horizontal: false, vertical: true)
                    .onChange(of: selected, initial: true) { scroll.scrollTo(selected) }
            }
        }
    }

    @ViewBuilder private func tabButton(_ tab: PanelTab) -> some View {
        if let select {
            Button { select(tab.id) } label: { chip(tab) }.buttonStyle(.plain).accessibilityLabel(tab.label)
        } else {
            chip(tab)
        }
    }

    private func move(_ key: PanelKey) -> KeyPress.Result {
        let kinds = tabs.compactMap { PanelKind(rawValue: $0.id) }
        guard let select, let from = PanelKind(rawValue: selected), let next = PanelRules.tab(byKey: key, from: from, in: kinds) else { return .ignored }
        select(next.rawValue)
        return .handled
    }

    private func chip(_ tab: PanelTab) -> some View {
        let on = tab.id == selected
        return HStack(spacing: 0.375 * rem) {
            if let shape = tab.shape { PageIcon(shape, size: rem) } else { Image(systemName: tab.symbol).font(.system(size: rem)) }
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
    /// The page's icon, drawn in place of the symbol.
    var shape: PageIconShape?
    /// The shortcut the tip names, as the page's `data-tip-key`.
    var key: String?
    let action: () -> Void

    var body: some View {
        let side = 2 * GhostMetrics.current.rem
        Button(action: action) {
            icon.frame(width: side, height: side).phoneIconTouch()
                .contentShape(Rectangle())
        }
        .buttonStyle(FadeStyle()).help(key.map { "\(label) (\($0))" } ?? label).accessibilityLabel(label)
    }

    /// The plain style dims a disabled label by itself, so an opacity beside it faded the icon twice.
    private struct FadeStyle: ButtonStyle {
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.foregroundStyle(Color.ghost.foreground).opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
        }
    }

    @ViewBuilder private var icon: some View {
        if let shape { PageIcon(shape, size: GhostMetrics.current.rem) } else { Image(systemName: symbol).font(.system(size: GhostMetrics.current.rem)) }
    }
}
