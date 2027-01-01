import SwiftUI
import WidgetKit

/// A fixed complication with no data of its own. A tap opens the watch app on its record screen.
@main
struct RecordComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GhostShellRecord", provider: RecordProvider()) { _ in
            RecordEntryView()
        }
        .configurationDisplayName("GhostShell")
        .description("Start a recording.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

private struct RecordEntry: TimelineEntry {
    let date: Date
}

private struct RecordProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecordEntry { RecordEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (RecordEntry) -> Void) {
        completion(RecordEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<RecordEntry>) -> Void) {
        completion(Timeline(entries: [RecordEntry(date: .now)], policy: .never))
    }
}

private struct RecordEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        ComplicationView(family: family, tinted: renderingMode != .fullColor)
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(ComplicationLink.url)
    }
}
