import Foundation
import GhostShellKit
import WatchConnectivity

/// How the watch asks a question. The phone answers in the app and a Debug fixture answers in tests.
protocol Relay: Sendable {
    func ask(_ request: WatchRequest) async -> WatchResponse
}

/// The only road off the watch: a message to the iPhone app. The watch holds no token, no address and no GhostShellClient.
/// Recordings use the same road as a queued file, and the iPhone's inbox, its results and the file's arrival come back as `events`.
final class PhoneLink: NSObject, Relay, RecordingTransport, WCSessionDelegate, @unchecked Sendable {
    let events: AsyncStream<RecordingEvent>
    private let publish: AsyncStream<RecordingEvent>.Continuation

    override init() {
        (events, publish) = AsyncStream.makeStream()
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Recordings

    var isReachable: Bool { WCSession.default.isReachable }

    func send(file: URL, id: String) -> Bool {
        let session = WCSession.default
        guard session.activationState == .activated, let metadata = WatchRelay.pack(RecordingMeta(id: id)) else { return false }
        guard !outstanding().contains(id) else { return true }
        session.transferFile(file, metadata: metadata)
        return true
    }

    func cancel(id: String) {
        for transfer in WCSession.default.outstandingFileTransfers where RecordingMeta.id(from: transfer.file.metadata) == id { transfer.cancel() }
    }

    func outstanding() -> Set<String> {
        Set(WCSession.default.outstandingFileTransfers.compactMap { RecordingMeta.id(from: $0.file.metadata) })
    }

    func ask(_ request: WatchRequest) async -> WatchResponse {
        let session = WCSession.default
        // The session takes a moment to activate after launch. Asking before then would read as an unreachable phone.
        for _ in 0..<30 where session.activationState != .activated { try? await Task.sleep(for: .milliseconds(100)) }
        guard session.activationState == .activated, session.isReachable, let message = WatchRelay.pack(request) else {
            return WatchResponse(.problem(.phoneUnreachable))
        }
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            session.sendMessage(message) { reply in
                once.finish(WatchRelay.unpack(WatchResponse.self, from: reply) ?? WatchResponse(.problem(.outOfDate)))
            } errorHandler: { _ in
                once.finish(WatchResponse(.problem(.phoneUnreachable)))
            }
            // The reply handlers can go uncalled, so the ask times out itself.
            // A reply that lands later is harmless: the kept reply goes again with the same replyID, which the phone answers once.
            Task {
                try? await Task.sleep(for: Self.timeout)
                once.finish(WatchResponse(.problem(.phoneUnreachable)))
            }
        }
    }

    /// The phone waits up to 6 seconds for a status frame and then the server, so this leaves room for a slow network.
    private static let timeout = Duration.seconds(20)

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        // The iPhone's last context is kept by the system, so a watch that was off when it was sent still reads it here.
        if let context = RecordingEvent.context(from: session.receivedApplicationContext) { publish.yield(context) }
        publish.yield(.activated)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let context = RecordingEvent.context(from: applicationContext) { publish.yield(context) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let result = RecordingEvent.result(from: userInfo) { publish.yield(result) }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard error == nil, let id = RecordingMeta.id(from: fileTransfer.file.metadata) else { return }
        publish.yield(.transferred(id: id))
    }
}

/// Resumes the ask once, from whichever of the reply, the error or the timeout comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<WatchResponse, Never>?

    init(_ continuation: CheckedContinuation<WatchResponse, Never>) { self.continuation = continuation }

    func finish(_ response: WatchResponse) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: response)
    }
}
