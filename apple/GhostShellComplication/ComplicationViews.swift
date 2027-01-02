import GhostShellKit
import SwiftUI
import WidgetKit

/// The tap on the complication, which the watch app routes to its record screen.
enum ComplicationLink {
    static let url = URL(string: "ghostshell-watch://record")!

    static func matches(_ other: URL) -> Bool { other.scheme == url.scheme && other.host() == url.host() }
}

/// The complication's four slots. The family comes in as a value, because a widget's environment cannot be set and the Debug gallery draws every slot.
struct ComplicationView: View {
    let family: WidgetFamily

    var body: some View {
        slot
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("GhostShell, record")
    }

    @ViewBuilder private var slot: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                mark.scaleEffect(0.6)
            }
        case .accessoryRectangular:
            HStack(spacing: 6) {
                mark.padding(.vertical, 6)
                VStack(alignment: .leading) {
                    Text("GhostShell").font(.headline)
                    Text("Record")
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
        case .accessoryInline:
            Text("GhostShell")
        default:
            // The corner sits against the bezel, so the mark stays about as big as the circular one.
            mark.scaleEffect(0.8)
        }
    }

    private var mark: some View {
        ZStack {
            ShellPlates()
            // The eye: radius 2.5 on the mark's 24-unit box.
            Circle().scale(5.0 / 24)
        }
        .aspectRatio(1, contentMode: .fit)
        // White, so a face that tints the accented part gives it the tint at full strength.
        .foregroundStyle(.white)
        .widgetAccentable()
    }
}
