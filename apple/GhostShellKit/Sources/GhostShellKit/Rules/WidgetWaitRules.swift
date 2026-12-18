import Foundation

/// The place held in the chat for a widget while Claude writes it, as `public/ui/widget-wait.js` decides it. Change them together.
public enum WidgetWait {
    public static let defaultText = "Drawing a widget"
    /// How long each phrase of the call shows before the next one.
    public static let rotateMs = 2200
    /// How long the place is kept once the call has left the live list, if the widget's own row has not reached the thread by then.
    public static let holdMs: Double = 10_000

    public struct Hold: Hashable, Sendable {
        public var id: String
        public var loading: [String]
        /// The first look that found the call gone, in milliseconds. Nil while the call is live.
        public var since: Double?
    }

    /// The newest widget call without a row is held while it is live. Once it has gone from the list the place stays until its row arrives, but
    /// no longer than `holdMs` from the first look that found it gone.
    public static func nextHold(held: Hold?, tools: [ChatWork.Tool], inThread: (String) -> Bool, now: Double) -> Hold? {
        if let latest = tools.last(where: { $0.name.hasSuffix("__show_widget") && !$0.id.isEmpty && !inThread($0.id) }) {
            return Hold(id: latest.id, loading: latest.loading, since: nil)
        }
        guard var held, !inThread(held.id) else { return nil }
        held.since = held.since ?? now
        return now - held.since! >= holdMs ? nil : held
    }

    /// The call's own phrases in turn, or the default until it has sent one.
    public static func text(loading: [String], step: Int) -> String {
        loading.isEmpty ? defaultText : loading[step % loading.count]
    }

    /// How far across the card the sheen is, from -1 (off the left edge) to 1 (off the right), `seconds` into its 2800ms loop. It waits for the first fifth,
    /// then sweeps with the page's `cubic-bezier(0.25, 1, 0.5, 1)`, which `1 - (1 - t)^4` follows closely.
    public static func sheenOffset(at seconds: Double) -> Double {
        let p = seconds.truncatingRemainder(dividingBy: 2.8) / 2.8
        guard p > 0.2 else { return -1 }
        let t = (p - 0.2) / 0.8
        return (1 - pow(1 - t, 4)) * 2 - 1
    }

    /// Whether the thread holds the row of this tool call.
    public static func hasRow(_ items: [ChatItem], id: String) -> Bool {
        items.reversed().contains { if case .tool(let call) = $0.body { call.id == id } else { false } }
    }
}
