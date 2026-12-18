#if os(macOS)
import GhostShellKit
import Observation

/// Every session's waiting chips, read from `GET /api/chips` when the page opens and again when the count in the sidebar moves or a Start or Dismiss settles one.
/// The rows press through `cards`, which is the same `ChipStore` a chat's card uses, so the folder and account checks are the card's.
@Observable @MainActor
final class ChipsPageStore {
    private(set) var chips: [ChipRecord]?
    private(set) var failure: String?
    private(set) var cards: ChipStore?
    @ObservationIgnored private var client: GhostShellClient?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var drawn = 0

    /// Called once the window is signed in. A second call keeps the first's client.
    func bind(_ app: AppModel) {
        guard cards == nil, let client = app.client else { return }
        self.client = client
        let cards = ChipStore(client: client, sessionID: "", refreshIndex: { [weak self, weak app] in
            await app?.refreshIndex()
            await self?.load()
        })
        cards.read = { [weak self] in
            await self?.load()
            return ChipList(chips: self?.chips ?? [])
        }
        self.cards = cards
    }

    /// An older answer that arrives after a newer one is dropped, as the page does. A failure keeps the chips already drawn.
    func load() async {
        guard let client else { return }
        asked += 1
        let mine = asked
        do {
            let found = try await client.waitingChips()
            if mine > drawn { drawn = mine; chips = found; failure = nil }
        } catch {
            failure = error.localizedDescription
        }
    }
}
#endif
