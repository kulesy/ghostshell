import Foundation

/// What the widget bar tells a screen reader, as `public/ui/widget.js` words it in its status line. Change them together.
public enum WidgetAskWords {
    public static func note(link: Bool) -> String {
        link ? "A widget wants to open a link. Choose Open link or Cancel." : "A widget wants to send a message. Choose Send or Cancel."
    }

    /// What the bar announces when it appears: its error, which the page reads out as an alert, or else the request.
    public static func shown(link: Bool, error: String) -> String { error.isEmpty ? note(link: link) : error }
}
