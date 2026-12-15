import Foundation

/// When the prompt box runs its text as a shell command. This mirrors `bangMode` and `leaveBang` in public/ui/terminal-rules.js.
public enum BangRules {
    /// The box is in command mode while its text starts with "!". A new session has no folder to run in and a server with no terminal has nowhere to run it,
    /// so neither is ever in it. Returns what follows the "!", trimmed, or nil when the box is not in command mode.
    // NOTE: [15 Dec 2026] EK - Only the prompt box calls this. A widget's prompt starting with "!" is an ordinary message and never a command.
    // See https://github.com/kulesy/ghostshell/issues/223.
    public static func command(in text: String, terminal: Bool, draft: Bool) -> String? {
        guard terminal, !draft, text.hasPrefix("!") else { return nil }
        return text.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text with command mode left: the "!" and the spaces after it go, and the command stays as a message.
    public static func leave(_ text: String) -> String {
        guard text.hasPrefix("!") else { return text }
        let rest = text.dropFirst()
        return String(rest.drop { $0.isWhitespace })
    }
}
