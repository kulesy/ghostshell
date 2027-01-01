import GhostShellKit
import SwiftUI
import WidgetKit

/// The tap on the complication, which the watch app routes to its record screen.
enum ComplicationLink {
    static let url = URL(string: "ghostshell-watch://record")!

    static func matches(_ other: URL) -> Bool { other.scheme == url.scheme && other.host() == url.host() }
}

/// The complication's four slots. The family and tint come in as values, because a widget's environment cannot be set and the Debug gallery draws every case.
struct ComplicationView: View {
    let family: WidgetFamily
    let tinted: Bool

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
                mark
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
            mark
        }
    }

    private var mark: some View {
        ZStack {
            ShellPlates()
            // The eye: radius 2.5 on the mark's 24-unit box.
            Circle().scale(5.0 / 24)
        }
        .aspectRatio(1, contentMode: .fit)
        .foregroundStyle(tinted ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
        .widgetAccentable()
    }
}
