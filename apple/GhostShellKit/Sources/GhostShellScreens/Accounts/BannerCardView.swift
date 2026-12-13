import GhostShellKit
import SwiftUI

/// One banner: a compact callout with a 1px border. The warning tone gets a triangle and the page's warning colours, the rest the muted ground.
struct BannerCardView: View {
    let card: BannerCard
    var problem = ""
    var busy = false
    var onAction: () -> Void = {}
    var onForce: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var ink: Color { card.warning ? Color.ghost.warningForeground : Color.ghost.foreground }
    private var quiet: Color { card.warning ? Color.ghost.warningForeground : Color.ghost.mutedForeground }

    // The phone takes the page's card: 15pt title, 14pt words at 1.5 and the gaps the page's margins make. The Mac keeps its compact one.
    private var titleSize: CGFloat { macOr(14, 15) }
    private var textSize: CGFloat { macOr(13, 14) }

    var body: some View {
        let shape = GhostShape(macOr(GhostRadius.base, GhostRadius.xl))
        VStack(alignment: .leading, spacing: macOr(6, 0)) {
            if !card.title.isEmpty {
                HStack(alignment: macOr(.firstTextBaseline, .top), spacing: macOr(6, 6.4)) {
                    if card.warning { warningIcon }
                    Text(card.title).font(.geist(titleSize, weight: .semibold)).ghostLeading(titleSize, macOr(1.2, 1.35)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(card.text).font(.geist(textSize)).foregroundStyle(quiet).ghostLeading(textSize, macOr(1.2, 1.5)).fixedSize(horizontal: false, vertical: true).padding(.top, card.title.isEmpty ? 0 : macOr(0, 4))
            if !card.steps.isEmpty {
                steps.padding(.top, macOr(0, 8))
                Text(card.caution).font(.geist(textSize)).foregroundStyle(quiet).ghostLeading(textSize, macOr(1.2, 1.5)).fixedSize(horizontal: false, vertical: true).padding(.top, macOr(0, 4))
            }
            if !card.changes.isEmpty { changes.padding(.top, macOr(0, 8)) }
            if !problem.isEmpty || !card.problem.isEmpty { Notice(text: problem.isEmpty ? card.problem : problem).padding(.top, macOr(0, 8)) }
            else if !card.progress.isEmpty {
                Text(card.progress).font(.geist(13)).foregroundStyle(quiet).ghostLeading(13, macOr(1.2, 1.5)).fixedSize(horizontal: false, vertical: true).padding(.top, macOr(0, 8))
            }
            buttons.padding(.top, macOr(0, 10.4))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, macOr(12, 13.6))
        .padding(.vertical, macOr(10, 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card.warning ? Color.ghost.warningMuted : Color.ghost.card, in: shape)
        .overlay { shape.strokeBorder(card.warning ? Color.ghost.warning : Color.ghost.border, lineWidth: 1) }
        .shadow(color: .black.opacity(macOr(card.warning ? 0 : 0.06, 0)), radius: 2, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.title)
    }

    private var warningIcon: some View {
        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            #if os(iOS)
            // The page's 1rem icon sits 3pt down from the top of the title's line.
            .font(.system(size: 14)).frame(width: 16, height: 16).padding(.top, 3)
            #endif
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: macOr(2, 2.4)) {
            ForEach(Array(card.steps.enumerated()), id: \.offset) { n, step in
                #if os(macOS)
                Text(verbatim: "\(n + 1). \(step)").font(.geist(13)).fixedSize(horizontal: false, vertical: true)
                #else
                // The page's ordered list: the number hangs in a 1.4rem gutter, so wrapped lines align with the words.
                marked(Text(verbatim: "\(n + 1)."), Text(verbatim: step))
                #endif
            }
        }
        .padding(.leading, macOr(16, 0))
    }

    #if os(iOS)
    /// One list item as the page draws it: the marker right aligned in the gutter, then the words.
    private func marked(_ marker: Text, bullet: Bool = false, _ words: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            marker.padding(.trailing, 4).frame(width: bullet ? 17.6 : 22.4, alignment: .trailing).accessibilityHidden(bullet)
            words.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.geist(13))
        .ghostLeading(13)
        .fixedSize(horizontal: false, vertical: true)
    }
    #endif

    private var changes: some View {
        VStack(alignment: .leading, spacing: macOr(2, 2.4)) {
            ForEach(Array(card.changes.enumerated()), id: \.offset) { _, change in
                #if os(macOS)
                // The page lists each change as a bullet with an ink, underlined link.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\u{2022}").accessibilityHidden(true)
                    Group {
                        if let url = change.url { Link(change.title, destination: url).foregroundStyle(ink).underline() } else { Text(change.title) }
                    }
                    .lineLimit(2)
                }
                .font(.geist(13))
                #else
                marked(Text(verbatim: "\u{2022}"), bullet: true, Group {
                    if let url = change.url { Link(change.title, destination: url).foregroundStyle(ink).underline() } else { Text(change.title) }
                })
                #endif
            }
            if card.more > 0 {
                #if os(macOS)
                Text("and \(card.more) more").font(.geist(13)).foregroundStyle(quiet)
                #else
                marked(Text(verbatim: "\u{2022}"), bullet: true, Text("and \(card.more) more"))
                #endif
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if card.action != nil || card.force != nil || card.dismiss != nil {
            // The Mac's narrow sidebar has no room for the buttons side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttonRow }
                VStack(alignment: .leading, spacing: 4) { buttonRow }
            }
        }
    }

    @ViewBuilder private var buttonRow: some View {
        // The page's offer buttons are 36pt tall with 16pt sides; the Mac keeps its compact ones.
        let size = macOr(GhostButtonStyle.Size.compact, .offer)
        let waiting = busy || card.action?.busy == true
        if let action = card.action {
            Button(action.label, action: onAction).disabled(waiting || action.blocked).buttonStyle(.ghost(.primary, size: size))
        }
        if let force = card.force, let onForce {
            // Force stays live while the update waits on running chats, the one time it is needed.
            Button(force, action: onForce).disabled(busy).buttonStyle(.ghost(.outline, size: size))
        }
        if let dismiss = card.dismiss, let onDismiss {
            Button(dismiss, action: onDismiss).disabled(busy).buttonStyle(.ghost(.ghost, size: size))
        }
    }
}
