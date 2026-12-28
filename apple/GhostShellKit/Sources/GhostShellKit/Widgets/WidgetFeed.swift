import Foundation

/// A widget's `data_source`, fed as public/ui/widget-data-rules.js feeds it: asked at once, and again an interval after each answer, sooner after an error or a settling one, while the widget shows.
/// Each answer is a JSON object as text, `{data, at, settling?}` or `{error}`, which goes into the frame as written.
@MainActor
public final class WidgetFeed {
    /// Runs a closure after a time, and hands back what cancels it.
    public typealias Wait = @MainActor (Duration, @escaping @MainActor () -> Void) -> @MainActor () -> Void

    /// An answer that is an error, or says it is settling, is asked again this soon.
    public nonisolated static let retrySeconds = 10

    private let every: Duration
    private let ask: @MainActor () async throws -> String
    private let send: @MainActor (String) -> Void
    private let wait: Wait
    private var shown: Bool
    private var busy = false
    private var stopped = false
    private var cancelWait: (@MainActor () -> Void)?

    /// Seconds between asks: 60 unless the source says, and kept between 30 and 3600.
    public nonisolated static func everySeconds(_ source: JSONValue) -> Int {
        guard let asked = source["every_seconds"]?.number, asked.isFinite else { return 60 }
        return Int(min(3600, max(30, asked.rounded())))
    }

    public init(every: Duration, shown: Bool, ask: @escaping @MainActor () async throws -> String, send: @escaping @MainActor (String) -> Void,
                wait: @escaping Wait = WidgetFeed.sleep) {
        self.every = every
        self.shown = shown
        self.ask = ask
        self.send = send
        self.wait = wait
        poll()
    }

    /// Nothing is asked while the widget does not show, and it asks at once when it shows again.
    public func setShown(_ next: Bool) {
        guard next != shown else { return }
        shown = next
        if next { poll() } else { unwait() }
    }

    public func stop() {
        stopped = true
        unwait()
    }

    public static let sleep: Wait = { time, then in
        let timer = Task { @MainActor in
            try? await Task.sleep(for: time)
            if !Task.isCancelled { then() }
        }
        return { timer.cancel() }
    }

    private static func retries(_ answer: String) -> Bool {
        guard let reply = try? JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any] else { return false }
        return reply["error"] != nil || reply["settling"] as? Bool == true
    }

    private func unwait() {
        cancelWait?()
        cancelWait = nil
    }

    private func poll() {
        unwait()
        guard !stopped, !busy, shown else { return }
        busy = true
        Task {
            let answer: String
            do { answer = try await ask() } catch { answer = JSONValue.object(["error": .string(error.localizedDescription)]).compact() }
            busy = false
            guard !stopped else { return }
            send(answer)
            if shown { cancelWait = wait(Self.retries(answer) ? .seconds(Self.retrySeconds) : every) { [weak self] in self?.poll() } }
        }
    }
}
