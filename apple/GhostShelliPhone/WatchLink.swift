import GhostShellKit
import GhostShellScreens
import WatchConnectivity

/// Answers the watch app. The watch never sees the token: each request is run here with the app's own client, and only the answer goes back.
/// It also takes the watch's recordings, which `RecordingProcessor` turns into one message in the inbox session the owner chose.
final class WatchLink: NSObject, WCSessionDelegate, Sendable {
    private struct Reply: @unchecked Sendable { let send: ([String: Any]) -> Void }

    private let model: AppModel
    private let handler = WatchRelayHandler(ledger: DefaultsWatchStore())
    private let inbox: WatchInboxStore
    private let transcriber: SpeechTranscriber
    private let queue: RecordingQueue?
    private let processor: RecordingProcessor?

    // NOTE: [9 Nov 2026] EK - Start this in the App's init, not in a scene. A message from the watch can launch the app in the background, and no scene exists then.
    @MainActor init(model: AppModel) {
        self.model = model
        let store = DefaultsWatchStore()
        let inbox = WatchInboxStore(store: store)
        let transcriber = SpeechTranscriber()
        (self.inbox, self.transcriber) = (inbox, transcriber)
        let queue = (try? RecordingFiles.directory()).map { RecordingQueue(directory: $0, store: store) }
        self.queue = queue
        processor = queue.map {
            RecordingProcessor(
                queue: $0, ledger: store, inbox: { inbox.inbox }, transcriber: transcriber,
                sessions: ClientRecordingSessions { await model.start(); return await model.client },
                tell: { result in if let info = WatchRelay.pack(result) { WCSession.default.transferUserInfo(info) } },
                inboxGone: { id in Task { @MainActor in model.watchInbox?.clear(ifChosen: id) } })
        }
        super.init()
        model.watchInbox = WatchInboxChoice(
            store: inbox, askForSpeech: { await SpeechTranscriber.askPermission() }, changed: { [weak self] in self?.inboxChanged() })
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let reply = Reply(send: replyHandler)
        guard let request = WatchRelay.unpack(WatchRequest.self, from: message) else {
            reply.send(WatchRelay.pack(WatchResponse(.problem(.invalid))) ?? [:])
            return
        }
        Task {
            // A launch from the watch has not read the Keychain yet. `start` does nothing the second time.
            await model.start()
            let answer = await handler.handle(request, client: await model.client)
            reply.send(WatchRelay.pack(answer) ?? [:])
            // An answered question frees an inbox that was holding recordings.
            if answer.body == .sent || answer.body == .answeredElsewhere { await processor?.run() }
        }
    }

    // The file is gone when this returns, so it is moved here and the work happens after.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let id = RecordingMeta.id(from: file.metadata) else { return }
        guard let queue, queue.adopt(file.fileURL, id: id) != .refused else {
            if let info = WatchRelay.pack(RecordingResult(id: id, outcome: .failed)) { session.transferUserInfo(info) }
            return
        }
        Task { await processor?.run() }
    }

    /// The app came to the front. A recording may have arrived while it slept, and the speech permission may have changed in Settings.
    func becameActive() {
        pushContext()
        Task { await processor?.run() }
    }

    private func inboxChanged() {
        pushContext()
        Task { await processor?.run() }
    }

    /// Tells the watch which inbox it records for and whether speech works. A context that has not changed is not sent again.
    private func pushContext() {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else { return }
        let context = WatchContext(inbox: inbox.inbox, speechReady: transcriber.isReady)
        guard WatchRelay.unpack(WatchContext.self, from: session.applicationContext) != context, let info = WatchRelay.pack(context) else { return }
        try? session.updateApplicationContext(info)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        pushContext()
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
