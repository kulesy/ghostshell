import GhostShellKit
import Observation
import SwiftUI

/// The one session the owner chose on the iPhone to take the watch's recordings. The iPhone app sets `AppModel.watchInbox`. The Mac sets none, so it has no menu item.
@Observable @MainActor
public final class WatchInboxChoice {
    public private(set) var chosen: RecordingInbox?

    private let store: WatchInboxStore
    private let askForSpeech: @MainActor () async -> Void
    private let changed: @MainActor () -> Void

    /// `askForSpeech` shows the system's speech permission prompt, and `changed` runs after the choice is saved so the watch is told and any waiting recordings go.
    public init(store: WatchInboxStore, askForSpeech: @escaping @MainActor () async -> Void, changed: @escaping @MainActor () -> Void) {
        (self.store, self.askForSpeech, self.changed) = (store, askForSpeech, changed)
        chosen = store.inbox
    }

    /// Chooses the row, or clears the choice when it is the one already chosen.
    public func toggle(_ row: SessionRow) async {
        if chosen?.id == row.id {
            save(nil)
            return
        }
        let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        save(RecordingInbox(id: row.id, title: title.isEmpty ? "Untitled" : String(title.prefix(80))))
        // The prompt only shows while the app is in front, which it is for a tap in its own menu.
        await askForSpeech()
        changed()
    }

    /// Clears the choice when `id` is still the chosen session, for an inbox the server no longer has.
    public func clear(ifChosen id: String) {
        if chosen?.id == id { save(nil) }
    }

    private func save(_ inbox: RecordingInbox?) {
        chosen = inbox
        store.set(inbox)
        changed()
    }
}

#if os(iOS)
/// The row menu's "Watch inbox" item, with a checkmark on the chosen session. A routine's row is not a session the watch can send to.
struct WatchInboxMenuItem: View {
    @Environment(AppModel.self) private var model
    let row: SessionRow

    var body: some View {
        if let choice = model.watchInbox, row.routine == nil, !row.archived {
            Button { Task { await choice.toggle(row) } } label: {
                Label("Watch inbox", systemImage: choice.chosen?.id == row.id ? "checkmark" : "applewatch")
            }
        }
    }
}
#endif
