import Foundation

/// What the widget bar tells a screen reader, as `public/ui/widget.js` words it in its status line. Change them together.
public enum WidgetAskWords {
    public static func note(link: Bool) -> String {
        link ? "A widget wants to open a link. Choose Open link or Cancel." : "A widget wants to send a message. Choose Send or Cancel."
    }
}
