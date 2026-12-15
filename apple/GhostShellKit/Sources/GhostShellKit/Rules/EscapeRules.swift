import Foundation

/// When Escape stops a busy chat. Ported from the keydown listener in public/ui/composer.js (`layoutEffect` near the `ctrl.stop` call). Change them together.
public enum EscapeRules {
    /// The page ignores the key while an input method is composing, and when something nearer the key has used it: a menu, dialog, panel, find bar, viewer,
    /// command mode or the slash list. It never stops a draft, which has no turn to stop.
    public static func stops(draft: Bool, busy: Bool, composing: Bool, used: Bool) -> Bool {
        !draft && busy && !composing && !used
    }
}
