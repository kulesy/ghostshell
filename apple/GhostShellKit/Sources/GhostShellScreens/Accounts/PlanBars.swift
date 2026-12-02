import GhostShellKit
import SwiftUI

/// The plan usage rows: a label, the percent, an 8pt bar and the reset line. The iPhone rounds the bar ends and tints each track from its fill like the page. Amber and red are only for the rows the server marks.
struct PlanBars: View {
    let rows: [PlanRow]
    /// The Accounts page sets the label, percent and reset line like the page, and the context popover keeps its smaller ones.
    var page = false

    var body: some View {
        VStack(alignment: .leading, spacing: macOr(10, page ? 16 : 10)) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: macOr(3, page ? 6 : 3)) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.label).font(page ? .geist(ghostBodySize) : .callout).foregroundStyle(page ? Color.ghost.foreground : .primary)
                        Spacer(minLength: 8)
                        Text(page ? "\(row.percent)%" : row.text).font(page ? .geist(ghostBodySize) : .caption).foregroundStyle(page ? Color.ghost.foreground : .secondary).multilineTextAlignment(.trailing)
                    }
                    bar(Double(min(max(row.percent, 0), 100)), tint(row.severity))
                    if page, let reset = row.reset { Text(reset).ghostMuted(12).padding(.top, macOr(0, 4)) }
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
                Rectangle().fill(page ? macOr(Color.ghost.muted, color.opacity(0.2)) : Color.ghost.muted)
                Rectangle().fill(color).frame(width: box.size.width * percent / 100)
            }
            .clipShape(page ? macOr(AnyShape(GhostShape(GhostRadius.sm)), AnyShape(Capsule())) : AnyShape(GhostShape(GhostRadius.sm)))
        }
        .frame(height: 8)
    }

    private func tint(_ severity: PlanSeverity?) -> Color {
        switch severity {
        case .critical?: Color.ghost.destructive
        case .warning?: Color.ghost.warning
        default: Color.ghost.primary
        }
    }
}
