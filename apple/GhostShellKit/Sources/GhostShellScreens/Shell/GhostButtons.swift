import SwiftUI

/// The page's button looks, `.btn`, `.btn[data-variant="outline"]`, `.btn[data-variant="destructive"]` and `.btn[data-variant="ghost"]` in `public/app.css`, at phone width.
public struct GhostButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case primary, outline, floating, destructive, ghost }
    public enum Size: Sendable { case regular, compact, icon, xs, offer }

    let kind: Kind
    let size: Size
    let radius: CGFloat?
    let fills: Bool
    let holdsLayout: Bool
    let rounded: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var colorScheme

    /// `holdsLayout` keeps a button at the size the page draws and lets a thumb hit the 44pt around it, for a place that cannot grow.
    public init(_ kind: Kind = .primary, size: Size = .regular, radius: CGFloat? = nil, fills: Bool = false, holdsLayout: Bool = false, rounded: Bool = false) {
        (self.kind, self.size, self.radius, self.fills, self.holdsLayout, self.rounded) = (kind, size, radius, fills, holdsLayout, rounded)
    }

    private static let rem = GhostMetrics.current.rem
    #if os(iOS)
    private static let touch: CGFloat = 44
    #else
    private static let touch: CGFloat = 2.25 * rem
    #endif

    private var foreground: Color {
        switch kind {
        case .primary: Color.ghost.primaryForeground
        case .destructive: Color.white
        case .outline, .floating, .ghost: Color.ghost.foreground
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: Color.ghost.primary
        // The page's dark destructive fill is 60% of the red, since the full red fails contrast with white text. `public/app.css`.
        case .destructive: colorScheme == .dark ? Color.ghost.destructive.opacity(0.6) : Color.ghost.destructive
        case .outline: colorScheme == .dark ? Color.ghost.input.opacity(0.3) : Color.ghost.background
        // An outline button over the thread stays solid in dark, so the text behind it does not show. `.btn.scroll-end` in `public/app.css`.
        case .floating: Color.ghost.background
        case .ghost: Color.clear
        }
    }

    private var height: CGFloat { size == .regular ? Self.touch : (size == .offer ? 2.25 : size == .xs ? 1.5 : 2) * Self.rem }

    private var outlined: Bool { kind == .outline || kind == .floating }

    public func makeBody(configuration: Configuration) -> some View {
        // The page's button is `--radius-md` whatever a phone screen rounds it to, so the Mac's bevel does not follow `radius`. A `rounded` button is a page without `ghost.css`, drawn at `radius`.
        #if os(macOS)
        let shape = rounded ? GhostShape(radius ?? GhostRadius.md, rounded: true) : GhostShape(GhostRadius.md)
        #else
        let shape = GhostShape(radius ?? GhostRadius.sm)
        #endif
        configuration.label
            // The page fades a disabled button once, as a whole. The Mac dims a disabled label by itself too, so the label is told it is live.
            .environment(\.isEnabled, true)
            .font(.geist((size == .xs ? 0.75 : 0.875) * Self.rem, weight: .medium))
            // The label keeps its width, as the page's flex buttons do, so a row shares out the rest and no label wraps or truncates.
            .fixedSize(horizontal: true, vertical: false)
            // The button's height is fixed, so its label stops growing at the largest standard text size rather than spilling out.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(foreground)
            .padding(.horizontal, size == .icon ? 0 : (size == .xs ? 0.5 : size == .compact ? 0.75 : 1) * Self.rem)
            .frame(width: size == .icon ? 2 * Self.rem : nil, height: height)
            .frame(maxWidth: fills ? .infinity : nil)
            .background { shape.fill(fill).shadow(color: .black.opacity(outlined ? 0.05 : 0), radius: 1, y: 1) }
            .overlay { if outlined { shape.strokeBorder(colorScheme == .dark ? Color.ghost.input : Color.ghost.border, lineWidth: 1) } }
            // Without the group, opacity fades the label and the fill one by one, so a label over a fill shows a second fade.
            .compositingGroup()
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            #if os(iOS)
            .modifier(Touch(icon: size == .icon, drawn: holdsLayout && size == .icon ? 2 * Self.rem : nil))
            // The page draws these shorter than 44pt, so the touch area hangs outside the layout.
            .padding(.vertical, size == .offer || (holdsLayout && size != .icon) ? -(44 - height) / 2 : 0)
            #else
            .contentShape(Rectangle())
            #endif
    }
}

#if os(iOS)
/// Only an icon needs the wider touch area. A min width on a filling button lets a row overlap its neighbours.
private struct Touch: ViewModifier {
    let icon: Bool
    let drawn: CGFloat?

    func body(content: Content) -> some View {
        if let drawn {
            content.phoneIconTouch(drawn: drawn)
        } else {
            content.frame(minWidth: icon ? 44 : nil, minHeight: 44).contentShape(Rectangle())
        }
    }
}
#endif

public extension ButtonStyle where Self == GhostButtonStyle {
    static func ghost(_ kind: GhostButtonStyle.Kind = .primary, size: GhostButtonStyle.Size = .regular, radius: CGFloat? = nil, fills: Bool = false, holdsLayout: Bool = false, rounded: Bool = false) -> GhostButtonStyle {
        GhostButtonStyle(kind, size: size, radius: radius, fills: fills, holdsLayout: holdsLayout, rounded: rounded)
    }
}
