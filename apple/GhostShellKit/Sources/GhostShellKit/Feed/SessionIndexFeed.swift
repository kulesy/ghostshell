import Foundation

public enum FeedConnection: Sendable, Equatable { case connecting, live, unreachable }

public enum FeedUpdate: Sendable, Equatable {
    case index(SessionIndex)
    case connection(FeedConnection)
    /// Why the first list has not arrived, in the page's words. Never sent once a list has.
    case loadFailed(String)
}

/// The live list of sessions. Callers read `updates` and call `pause` and `resume` as the app hides and shows.
///
/// NOTE: [7 Nov 2026] EK - The server has no push for the index, so this polls `api/sessions` every 3 seconds. A push replaces the polling inside this type only.
public actor SessionIndexFeed {
    public nonisolated let updates: AsyncStream<FeedUpdate>

    private let fetch: @Sendable () async throws -> SessionIndex
    private let interval: Duration
    private let continuation: AsyncStream<FeedUpdate>.Continuation
    private var task: Task<Void, Never>?
    /// The newest list. `updates` can still be carrying it when `refresh` returns.
    public private(set) var last: SessionIndex?
    // Stays set until a look answers, since a newer look can win the ticket and still see `last` unchanged.
    private var redrawing = false
    private var lastFailure: String?
    // Tickets keep an older look, answering after a newer one, from putting the old index back.
    private var asked = 0
    private var answered = 0
    private var connection = FeedConnection.connecting
    private var stopped = false
    private var holding: (@Sendable @MainActor () -> Bool)?

    public init(fetch: @escaping @Sendable () async throws -> SessionIndex) {
        self.init(interval: .seconds(3), fetch: fetch)
    }

    init(interval: Duration, fetch: @escaping @Sendable () async throws -> SessionIndex) {
        self.interval = interval
        self.fetch = fetch
        (updates, continuation) = AsyncStream.makeStream()
    }

    /// Starts, or starts again after `pause`, with a look at once.
    public func resume() {
        guard !stopped, task == nil else { return }
        task = Task { await self.run() }
    }

    /// Looks now, so a change the app just made shows without waiting for the next look. The timed looks carry on as before.
    /// `redraw` reports the list even when it never changed, so a guess the server refused is drawn over.
    public func refresh(redraw: Bool = false) async {
        guard !stopped else { return }
        if redraw { redrawing = true }
        await poll()
    }

    /// Skips the timed looks while `held` says so, as the page skips its poll while a write is out. `refresh` still looks.
    public func hold(while held: @escaping @Sendable @MainActor () -> Bool) { holding = held }

    /// Stops looking while the app is hidden.
    public func pause() {
        task?.cancel()
        task = nil
    }

    /// Ends the feed for good.
    public func stop() {
        stopped = true
        pause()
        continuation.finish()
    }

    private func run() async {
        while !Task.isCancelled {
            let held = await holding?() ?? false
            if !held { await poll() }
            try? await Task.sleep(for: interval)
        }
    }

    private func poll() async {
        asked += 1
        let ticket = asked
        do {
            let index = try await fetch()
            guard !Task.isCancelled, ticket > answered else { return }
            answered = ticket
            report(.live)
            if redrawing || index != last {
                redrawing = false
                last = index
                continuation.yield(.index(index))
            }
        } catch GhostShellError.signedOut {
            stop()
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            let words = Self.words(error)
            if last == nil, words != lastFailure {
                lastFailure = words
                continuation.yield(.loadFailed(words))
            }
            report(.unreachable)
        }
    }

    /// The page prints the server's words, or "HTTP 500" when it sent none. See `api` in public/ui/api.js.
    private static func words(_ error: Error) -> String {
        if case GhostShellError.server(let status) = error, status > 0 { return "HTTP \(status)" }
        return error.localizedDescription
    }

    private func report(_ state: FeedConnection) {
        guard state != connection else { return }
        connection = state
        continuation.yield(.connection(state))
    }
}
