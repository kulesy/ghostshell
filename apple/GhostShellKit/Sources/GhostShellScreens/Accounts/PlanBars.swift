import GhostShellKit
import SwiftUI

/// The plan usage rows: a label, the percent, a half rem bar and the reset line. On the Accounts page the bar ends are round and each track is tinted from its fill, as the page draws them. Amber and red are only for the rows the server marks.
struct PlanBars: View {
    let rows: [PlanRow]
    /// The Accounts page sets the label, percent and reset line like the page, and the context popover keeps its smaller ones.
    var page = false
    private let rem = GhostMetrics.current.rem

    var body: some View {
        VStack(alignment: .leading, spacing: page ? rem : 10) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: page ? 0.375 * rem : 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.label).font(page ? .geist(rem) : .callout).foregroundStyle(page ? Color.ghost.foreground : .primary)
                        Spacer(minLength: page ? macOr(0.75 * rem, 8) : 8)
                        Text(page ? "\(row.percent)%" : row.text).font(page ? .geist(rem) : .caption).foregroundStyle(page ? Color.ghost.foreground : .secondary).multilineTextAlignment(.trailing)
                    }
                    bar(Double(min(max(row.percent, 0), 100)), tint(row.severity))
                    if page, let reset = row.reset { Text(reset).ghostMuted(0.75 * rem).padding(.top, 0.25 * rem) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(row.label), \(row.text)")
            }
        }
    }

    // A ProgressView tinted .primary draws almost no fill inside a dark popover, so the bar is drawn by hand like the context gauge.
    private func bar(_ percent: Double, _ color: Color) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Rectangle().fill(page ? color.opacity(0.2) : Color.ghost.muted)
                Rectangle().fill(color).frame(width: box.size.width * percent / 100)
            }
            .clipShape(page ? AnyShape(Capsule()) : AnyShape(GhostShape(GhostRadius.sm)))
        }
        .frame(height: page ? 0.5 * rem : 8)
    }

    private func tint(_ severity: PlanSeverity?) -> Color {
        switch severity {
        case .critical?: Color.ghost.destructive
        case .warning?: Color.ghost.warning
        default: Color.ghost.primary
        }
    }
}
