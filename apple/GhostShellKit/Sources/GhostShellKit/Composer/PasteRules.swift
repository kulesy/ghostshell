import Foundation

/// Mirrors the paste handler in public/ui/composer.js.
public enum PasteRules {
    /// A paste that holds files attaches them. One that also holds several lines or a tab stays text, as a spreadsheet copy does.
    public static func attaches(files: Int, text: String) -> Bool {
        files > 0 && !text.unicodeScalars.contains { $0 == "\n" || $0 == "\t" }
    }
}
