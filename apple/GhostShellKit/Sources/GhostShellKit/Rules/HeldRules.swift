import Foundation

/// One row drawn for the messages a waiting restart is keeping.
public enum HeldRow: Hashable, Sendable, Identifiable {
    case bubble(key: String, message: UserMessage, note: String?)
    case item(ChatItem)
    /// The note for a message with nothing of the owner's in it, on a line of its own.
    case note(key: String, text: String)

    public var id: String {
        switch self {
        case .bubble(let key, _, _), .note(let key, _): key
        case .item(let item): item.key
        }
    }
}

// NOTE: [31 Dec 2026] EK - These rules mirror heldRows in public/ui/transcript.js, so a change to the note or its place there belongs here too.
public enum HeldRules {
    public static func rows(_ held: [HeldMessage]) -> [HeldRow] {
        held.flatMap { message -> [HeldRow] in
            let words = note(message)
            let last = message.items.lastIndex { if case .user = $0.body { true } else { false } }
            var rows = message.items.enumerated().map { n, item -> HeldRow in
                let key = "held-\(message.key)-\(n)"
                if case .user(let user) = item.body { return .bubble(key: key, message: user, note: n == last ? words : nil) }
                var keyed = item
                keyed.key = key
                return .item(keyed)
            }
            if last == nil { rows.append(.note(key: "held-\(message.key)-note", text: words)) }
            return rows
        }
    }

    private static func note(_ message: HeldMessage) -> String {
        var waits = "Sends once GhostShell has restarted."
        if var why = message.why, !why.isEmpty {
            if why.hasSuffix(".") { why.removeLast() }
            waits = "Not sent yet: \(why). GhostShell tries again every minute."
        }
        return message.images > 0 ? "With \(plural(message.images, "picture", "pictures")). \(waits)" : waits
    }
}
