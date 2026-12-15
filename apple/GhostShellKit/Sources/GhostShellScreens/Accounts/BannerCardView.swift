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
    /// Set while the force question is closing, so its button takes the focus back.
    var forceFocus: FocusState<Bool>.Binding?

    private var ink: Color { card.warning ? Color.ghost.warningForeground : Color.ghost.foreground }
    private var quiet: Color { card.warning ? Color.ghost.warningForeground : Color.ghost.mutedForeground }

    // The page's sizes at 16pt to the rem. A pointer's page draws at 15.
    private let k = GhostMetrics.current.scale
    private var titleSize: CGFloat { 15 * k }
    private var textSize: CGFloat { 14 * k }
    private var listSize: CGFloat { 13 * k }

    var body: some View {
        let shape = GhostShape(GhostRadius.xl)
        VStack(alignment: .leading, spacing: 0) {
            if !card.title.isEmpty {
                HStack(alignment: .top, spacing: 6.4 * k) {
                    if card.warning { warningIcon }
                    Text(card.title).font(.geist(titleSize, weight: .semibold)).ghostLeading(titleSize, 1.35).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(card.text).font(.geist(textSize)).foregroundStyle(quiet).ghostLeading(textSize).fixedSize(horizontal: false, vertical: true).padding(.top, card.title.isEmpty ? 0 : 4 * k)
            if !card.steps.isEmpty {
                steps.padding(.top, 8 * k)
                Text(card.caution).font(.geist(textSize)).foregroundStyle(quiet).ghostLeading(textSize).fixedSize(horizontal: false, vertical: true).padding(.top, 4 * k)
            }
            if !card.changes.isEmpty { changes.padding(.top, 8 * k) }
            if !problem.isEmpty || !card.problem.isEmpty { Notice(text: problem.isEmpty ? card.problem : problem, size: textSize).padding(.top, 8 * k) }
            if showsProgress(card, refused: !problem.isEmpty) {
                Text(card.progress).font(.geist(listSize)).foregroundStyle(quiet).ghostLeading(listSize).fixedSize(horizontal: false, vertical: true).padding(.top, 8 * k)
            }
            buttons.padding(.top, 10.4 * k)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 13.6 * k)
        .padding(.vertical, 12 * k)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card.warning ? Color.ghost.warningMuted : Color.ghost.card, in: shape)
        .overlay { shape.strokeBorder(card.warning ? Color.ghost.warning : Color.ghost.border, lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.title)
    }

    /// The page's 1rem icon sits 3pt down from the top of the title's line.
    private var warningIcon: some View {
        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            .font(.system(size: 14 * k)).frame(width: 16 * k, height: 16 * k).padding(.top, 3 * k)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 2.4 * k) {
            // The page's ordered list: the number hangs in a 1.4rem gutter, so wrapped lines align with the words.
            ForEach(Array(card.steps.enumerated()), id: \.offset) { n, step in marked(number: n + 1, Text(verbatim: step)) }
        }
    }

    /// One list item as the page draws it: a number right aligned in its gutter, or WebKit's disc at the gutter's start, then the words.
    private func marked(number: Int? = nil, _ words: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let number {
                Text(verbatim: "\(number).").padding(.trailing, 4 * k).frame(width: 22.4 * k, alignment: .trailing)
            } else {
                Circle().frame(width: 4.5, height: 4.5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.25 }
                    .padding(.leading, 1.25).frame(width: 17.6 * k, alignment: .leading).accessibilityHidden(true)
            }
            words.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.geist(listSize))
        .ghostLeading(listSize)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 2.4 * k) {
            ForEach(Array(card.changes.enumerated()), id: \.offset) { _, change in
                marked(Group {
                    if let url = change.url { Link(change.title, destination: url).foregroundStyle(ink).underline() } else { Text(change.title) }
                })
            }
            if card.more > 0 { marked(Text("and \(card.more) more")) }
        }
    }

    @ViewBuilder private var buttons: some View {
        if card.action != nil || card.force != nil || card.dismiss != nil { FlowLayout(spacing: 8 * k) { buttonRow } }
    }

    @ViewBuilder private var buttonRow: some View {
        let waiting = busy || card.action?.busy == true
        if let action = card.action {
            Button(action.label, action: onAction).disabled(waiting || action.blocked).buttonStyle(.ghost(.primary, size: .offer))
        }
        if let force = card.force, let onForce {
            // Force stays live while the update waits on running chats, the one time it is needed.
            let button = Button(force, action: onForce).disabled(busy).buttonStyle(.ghost(.outline, size: .offer))
            if let forceFocus { button.focused(forceFocus) } else { button }
        }
        if let dismiss = card.dismiss, let onDismiss {
            Button(dismiss, action: onDismiss).disabled(busy).buttonStyle(.ghost(.ghost, size: .offer))
        }
    }
}
