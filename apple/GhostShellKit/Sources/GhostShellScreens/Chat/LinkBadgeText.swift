import GhostShellKit
import SwiftUI

/// Marks the empty gap left in a reply's text for a link's badge. The value is the link's address.
enum BadgeGapKey: AttributedStringKey {
    typealias Value = String
    static let name = "ghostshell.badgeGap"
}

/// Tags the gap in the laid out text, which an attributed string cannot do, so the overlay can find where the gap fell.
struct BadgeGapTag: TextAttribute {
    var url: String
}

/// The page's `.badge` box in points, so the room a line leaves for a badge is the room the drawn badge fills.
enum LinkBadgeSize {
    /// The page's `.link-badge` margin before the badge.
    static func margin(rem: CGFloat) -> CGFloat { 0.375 * rem }

    /// 1px border, 0.5rem padding, the 0.75rem mark, its 0.25rem gap and the word.
    static func width(_ badge: LinkBadgeFace, rem: CGFloat) -> CGFloat {
        2 * rem + 2 + GhostFace.sans(0.75 * rem, weight: .medium).width(of: badge.word)
    }

    /// 1rem line, 0.125rem padding either side and the border.
    static func height(rem: CGFloat) -> CGFloat { 1.25 * rem + 2 }

    /// How far the badge's top sits above the baseline of the text around it: its own baseline is 1rem and the border below its top, raised 0.0625rem.
    static func above(rem: CGFloat) -> CGFloat { 1.0625 * rem + 1 }

    /// The room the margin and the badge take in a line.
    static func room(_ badge: LinkBadgeFace, rem: CGFloat) -> CGFloat { margin(rem: rem) + width(badge, rem: rem) }
}

extension EnvironmentValues {
    /// Whether the replies drawn here carry link badges: a Claude message in the thread, as the page's `.msg.claude` in the transcript.
    @Entry var linkBadges = false
    /// Which badge's link the pointer is on in this block of text. Only the Mac thread's leaf moves it.
    @Entry var linkHover: LinkHover?
}

/// Carries the pointer from a link's text, which the thread's leaf knows, to the badge drawn after it, as the page opens the card from either.
@MainActor @Observable final class LinkHover {
    private(set) var badge: Int?

    func move(to next: Int?) { if next != badge { badge = next } }
}

extension Text {
    /// The text with each gap tagged, joined from pieces. Text with no gap is returned as it is.
    static func badged(_ text: AttributedString) -> Text {
        var out: Text?
        var from = text.startIndex
        func add(_ piece: Text) { out = out.map { $0 + piece } ?? piece }
        for run in text.runs {
            guard let url = run[BadgeGapKey.self] else { continue }
            if from < run.range.lowerBound { add(Text(AttributedString(text[from..<run.range.lowerBound]))) }
            add(Text(AttributedString(text[run.range])).customAttribute(BadgeGapTag(url: url)))
            from = run.range.upperBound
        }
        guard out != nil else { return Text(text) }
        if from < text.endIndex { add(Text(AttributedString(text[from...]))) }
        return out ?? Text(text)
    }
}

extension View {
    /// Draws the badge buttons over the gaps `Text.badged` left in this text.
    func linkBadgeOverlay() -> some View { modifier(LinkBadgeOverlay()) }
}

private struct LinkBadgeOverlay: ViewModifier {
    @Environment(\.linkBadges) private var on
    @Environment(\.linkHover) private var hover

    private struct Spot {
        var url: String
        var x: CGFloat
        var baseline: CGFloat
    }

    private static func spots(_ layout: Text.Layout) -> [Spot] {
        var out: [Spot] = []
        for line in layout {
            for run in line {
                guard let tag = run[BadgeGapTag.self] else { continue }
                let bounds = run.typographicBounds
                out.append(Spot(url: tag.url, x: bounds.rect.minX, baseline: bounds.rect.minY + bounds.ascent))
            }
        }
        return out
    }

    @ViewBuilder func body(content: Content) -> some View {
        if on {
            let rem = GhostMetrics.current.rem
            content.overlayPreferenceValue(Text.LayoutKey.self) { found in
                GeometryReader { geo in
                    if let item = found.first {
                        let origin = geo[item.origin]
                        let spots = Self.spots(item.layout)
                        ZStack(alignment: .topLeading) {
                            ForEach(Array(spots.enumerated()), id: \.offset) { index, spot in
                                LinkBadge(url: spot.url, onLink: hover?.badge == index)
                                    // The badge's own text must not publish a layout, or the leaf would read it ahead of the paragraph's.
                                    .transformPreference(Text.LayoutKey.self) { $0 = [] }
                                    .badgeZone()
                                    .padding(.leading, origin.x + spot.x + LinkBadgeSize.margin(rem: rem))
                                    .padding(.top, origin.y + spot.baseline - LinkBadgeSize.above(rem: rem))
                            }
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Tells the thread's selection where this badge is, so a press on it is not taken for a press on the text beneath. A no-op outside a Mac chat.
    func badgeZone() -> some View {
        #if os(macOS)
        modifier(BadgeZone())
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct BadgeZone: ViewModifier {
    @Environment(\.threadSelection) private var selection
    @State private var id = UUID()
    /// Kept so a badge that comes back into view is known again before its geometry changes.
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: ThreadSelection.space) } action: { frame = $0; selection?.setBadge(id, $0) }
            .onAppear { if let frame { selection?.setBadge(id, frame) } }
            .onDisappear { selection?.setBadge(id, nil) }
    }
}
#endif
