import Foundation
import GhostShellKit
import Observation

/// What the server says of the pull requests and issues a reply links to. It asks in batches, waits while a reply is still being written, asks again while
/// the server is still reading GitHub, and draws nothing for a server that cannot say.
@Observable @MainActor
public final class LinkStore {
    private(set) var book = LinkBook()
    @ObservationIgnored private var asking = Set<String>()
    /// The links each message on screen holds, so one message's new link asks about the others' too.
    @ObservationIgnored private var drawn: [UUID: [String]] = [:]

    public init() {}

    /// The answer the badge draws, or nil when there is none it can say anything of.
    func link(_ url: String) -> PullStatus? { book.link(url) }

    /// Records the links a message draws, or that it left the screen when `urls` is empty.
    func draw(_ urls: [String], for message: UUID) { drawn[message] = urls.isEmpty ? nil : urls }

    /// Keeps the badges of `urls` current while the caller's task lives: it holds for the reply to settle, then asks about every link drawn anywhere, as the
    /// page asks again when a link appears or the window comes back, and asks again every four seconds while the server is still reading any of them.
    func watch(_ urls: [String], client: GhostShellClient?, on: Bool) async {
        guard on, let client, !urls.isEmpty else { return }
        try? await Task.sleep(for: .seconds(LinkRules.hold))
        guard !Task.isCancelled else { return }
        var settling = await ask(allDrawn, client: client)
        while !Task.isCancelled, settling {
            try? await Task.sleep(for: .seconds(LinkRules.settle))
            guard !Task.isCancelled else { return }
            settling = await ask(allDrawn, client: client)
        }
    }

    private var allDrawn: [String] {
        var seen = Set<String>()
        return drawn.values.flatMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// Asks for the links whose answer is missing, unfinished or old, and says whether the server is still reading some. A failed ask keeps what is known.
    /// A link another message is already asking about counts as still reading, so this message takes over if that one leaves the screen.
    @discardableResult
    func ask(_ urls: [String], client: GhostShellClient) async -> Bool {
        let wanted = book.toAsk(urls)
        var settling = wanted.joined().contains { asking.contains($0) }
        let batches = wanted.map { group in group.filter { url in !asking.contains(url) } }.filter { !$0.isEmpty }
        for batch in batches {
            asking.formUnion(batch)
            let reply = try? await client.links(batch)
            asking.subtract(batch)
            if Task.isCancelled { return false }
            book.keep(batch, reply: reply)
            settling = settling || reply?.settling == true
        }
        return settling
    }
}
