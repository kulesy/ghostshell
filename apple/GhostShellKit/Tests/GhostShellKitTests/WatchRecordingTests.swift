import XCTest
@testable import GhostShellKit

private final class MemoryStore: WatchStore, @unchecked Sendable {
    private var items: [String: Data] = [:]
    private let lock = NSLock()
    func data(forKey key: String) -> Data? { lock.lock(); defer { lock.unlock() }; return items[key] }
    func save(_ data: Data?, forKey key: String) { lock.lock(); defer { lock.unlock() }; items[key] = data }
}

private final class Log<Value: Sendable>: @unchecked Sendable {
    private var values: [Value] = []
    private let lock = NSLock()
    func add(_ value: Value) { lock.lock(); values.append(value); lock.unlock() }
    var all: [Value] { lock.lock(); defer { lock.unlock() }; return values }
}

private struct FakeTranscriber: RecordingTranscriber {
    var text: Result<String, Error> = .success("buy milk")
    var isReady = true
    func transcribe(_ file: URL) async throws -> String { try text.get() }
}

private final class FakeSessions: RecordingSessions, @unchecked Sendable {
    var pending: Bool? = false
    var failure: Error?
    let sent = Log<String>()
    let sessionsAsked = Log<String>()
    func hasPendingCard(sessionID: String) async -> Bool? { pending }
    func send(_ text: String, to sessionID: String) async throws {
        if let failure { throw failure }
        sent.add(text)
        sessionsAsked.add(sessionID)
    }
}

/// Fails the request with the error in `failure`, or answers it with `status` and `body`.
private final class SendStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var failure: URLError.Code?
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = "{}"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if let code = Self.failure { client?.urlProtocol(self, didFailWithError: URLError(code)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class WatchRecordingTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("gs-recording-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func file(_ name: String = UUID().uuidString, bytes: Int = 100) throws -> URL {
        let url = folder.appendingPathComponent("incoming-\(name)")
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    private func meta(_ id: String, kind: String = RecordingMeta.recordingKind, version: Int = WatchRelay.version, extra: [String: Any] = [:]) -> [String: Any] {
        var meta = RecordingMeta(id: id)
        meta.kind = kind
        meta.version = version
        return (WatchRelay.pack(meta) ?? [:]).merging(extra) { $1 }
    }

    // MARK: Metadata

    func testOnlyAWellFormedRecordingNamesItselfByAUUID() {
        let id = UUID().uuidString
        XCTAssertEqual(RecordingMeta.id(from: meta(id)), id)
        XCTAssertEqual(RecordingMeta.id(from: meta(id.lowercased())), id)
        for bad in ["../../etc/passwd", "a/b", "", "abc", id + "/..", "\(id)\n", String(repeating: "A", count: 500)] {
            XCTAssertNil(RecordingMeta.id(from: meta(bad)), bad)
        }
        XCTAssertNil(RecordingMeta.id(from: meta(id, kind: "reply")))
        XCTAssertNil(RecordingMeta.id(from: meta(id, version: 99)))
        XCTAssertNil(RecordingMeta.id(from: meta(id, extra: ["session": "s1"])), "a watch must never name the session")
        XCTAssertNil(RecordingMeta.id(from: nil))
        XCTAssertNil(RecordingMeta.id(from: [:]))
        XCTAssertNil(RecordingMeta.id(from: ["gs": "not data"]))
    }

    func testTheWireTypesSurviveTheDictionary() throws {
        let context = WatchContext(inbox: RecordingInbox(id: "s1", title: "Inbox"), speechReady: true)
        XCTAssertEqual(WatchRelay.unpack(WatchContext.self, from: try XCTUnwrap(WatchRelay.pack(context))), context)
        let result = RecordingResult(id: UUID().uuidString, outcome: .delivered, inbox: "Inbox")
        XCTAssertEqual(WatchRelay.unpack(RecordingResult.self, from: try XCTUnwrap(WatchRelay.pack(result))), result)
    }

    func testWhatTheIPhoneSendsIsReadOnlyWhenItIsOfThisVersionAndItsIdIsAUUID() throws {
        let context = WatchContext(inbox: nil, speechReady: false)
        XCTAssertEqual(RecordingEvent.context(from: try XCTUnwrap(WatchRelay.pack(context))), .context(context))
        var old = context
        old.version = 99
        XCTAssertNil(RecordingEvent.context(from: try XCTUnwrap(WatchRelay.pack(old))))
        let id = UUID().uuidString
        let result = RecordingResult(id: id.lowercased(), outcome: .empty)
        XCTAssertEqual(RecordingEvent.result(from: try XCTUnwrap(WatchRelay.pack(result))), .result(RecordingResult(id: id, outcome: .empty)))
        XCTAssertNil(RecordingEvent.result(from: try XCTUnwrap(WatchRelay.pack(RecordingResult(id: "../x", outcome: .empty)))))
        XCTAssertNil(RecordingEvent.result(from: [:]))
    }

    func testTheInboxIsKeptAndCleared() {
        let inbox = WatchInboxStore(store: MemoryStore())
        XCTAssertNil(inbox.inbox)
        inbox.set(RecordingInbox(id: "s1", title: "Inbox"))
        XCTAssertEqual(inbox.inbox, RecordingInbox(id: "s1", title: "Inbox"))
        inbox.set(nil)
        XCTAssertNil(inbox.inbox)
    }

    // MARK: The iPhone's queue

    func testAReceivedFileIsMovedUnderItsIdAndKept() throws {
        let queue = RecordingQueue(directory: folder.appendingPathComponent("Recordings"), store: MemoryStore())
        let id = UUID().uuidString
        let incoming = try file()
        XCTAssertEqual(queue.adopt(incoming, id: id), .queued)
        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming.path))
        XCTAssertEqual(queue.url(for: id).lastPathComponent, "\(id).m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: queue.url(for: id).path))
        XCTAssertEqual(queue.entries.map(\.id), [id])
        let values = try queue.url(for: id).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testTheSameRecordingTwiceIsQueuedOnce() throws {
        let queue = RecordingQueue(directory: folder.appendingPathComponent("Recordings"), store: MemoryStore())
        let id = UUID().uuidString
        XCTAssertEqual(queue.adopt(try file("a"), id: id), .queued)
        XCTAssertEqual(queue.adopt(try file("b"), id: id), .duplicate)
        XCTAssertEqual(queue.entries.count, 1)
    }

    func testAnEmptyOrTooLargeFileAndAFullQueueAreRefused() throws {
        let queue = RecordingQueue(directory: folder.appendingPathComponent("Recordings"), store: MemoryStore())
        XCTAssertEqual(queue.adopt(try file("empty", bytes: 0), id: UUID().uuidString), .refused)
        XCTAssertEqual(queue.adopt(try file("big", bytes: WatchRelay.maxRecordingBytes + 1), id: UUID().uuidString), .refused)
        XCTAssertEqual(queue.adopt(try file("edge", bytes: WatchRelay.maxRecordingBytes), id: UUID().uuidString), .queued)
        for index in 0..<(RecordingQueue.limit - 1) { XCTAssertEqual(queue.adopt(try file("\(index)"), id: UUID().uuidString), .queued) }
        XCTAssertEqual(queue.adopt(try file("over"), id: UUID().uuidString), .refused)
    }

    func testSweepDeletesAudioNoEntryNames() throws {
        let directory = folder.appendingPathComponent("Recordings")
        let queue = RecordingQueue(directory: directory, store: MemoryStore())
        let id = UUID().uuidString
        _ = queue.adopt(try file(), id: id)
        let stray = RecordingFiles.url(for: UUID().uuidString, in: directory)
        try Data([1]).write(to: stray)
        queue.sweep()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stray.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: queue.url(for: id).path))
    }

    // MARK: The processor

    private struct Rig {
        let queue: RecordingQueue
        let sessions: FakeSessions
        let results: Log<RecordingResult>
        let processor: RecordingProcessor
        let ledger: MemoryStore
        let gone: Log<String>
    }

    private func rig(transcriber: FakeTranscriber = FakeTranscriber(), inbox: RecordingInbox? = RecordingInbox(id: "inbox", title: "Inbox"), sessions: FakeSessions = FakeSessions()) -> Rig {
        let queue = RecordingQueue(directory: folder.appendingPathComponent("Recordings"), store: MemoryStore())
        let results = Log<RecordingResult>()
        let ledger = MemoryStore()
        let gone = Log<String>()
        let processor = RecordingProcessor(queue: queue, ledger: ledger, inbox: { inbox }, transcriber: transcriber, sessions: sessions,
                                           tell: { results.add($0) }, inboxGone: { gone.add($0) })
        return Rig(queue: queue, sessions: sessions, results: results, processor: processor, ledger: ledger, gone: gone)
    }

    private func queued(_ rig: Rig) throws -> String {
        let id = UUID().uuidString
        XCTAssertEqual(rig.queue.adopt(try file(), id: id), .queued)
        return id
    }

    func testARecordingBecomesOneMessageInTheInboxAndItsAudioIsDeleted() async throws {
        let rig = rig()
        let id = try queued(rig)
        await rig.processor.run()
        XCTAssertEqual(rig.sessions.sent.all, ["buy milk"])
        XCTAssertEqual(rig.sessions.sessionsAsked.all, ["inbox"])
        XCTAssertEqual(rig.results.all, [RecordingResult(id: id, outcome: .delivered, inbox: "Inbox")])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
        XCTAssertTrue(rig.queue.entries.isEmpty)
    }

    func testARecordingThatArrivesAgainAfterItWentIsConfirmedAndNotSentTwice() async throws {
        let rig = rig()
        let id = UUID().uuidString
        _ = rig.queue.adopt(try file("1"), id: id)
        await rig.processor.run()
        _ = rig.queue.adopt(try file("2"), id: id)
        await rig.processor.run()
        XCTAssertEqual(rig.sessions.sent.all.count, 1)
        XCTAssertEqual(rig.results.all.map(\.outcome), [.delivered, .delivered])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
    }

    func testWithNoInboxTheRecordingWaitsWithItsAudio() async throws {
        let rig = rig(inbox: nil)
        let id = try queued(rig)
        await rig.processor.run()
        XCTAssertTrue(rig.sessions.sent.all.isEmpty)
        XCTAssertTrue(rig.results.all.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
    }

    func testWhenSpeechIsNotAllowedOrNotOnDeviceTheRecordingWaitsAndNothingGoesToAServer() async throws {
        for hold in [RecordingHold.speechNotAllowed, .onDeviceUnsupported] {
            let rig = rig(transcriber: FakeTranscriber(text: .failure(hold)))
            let id = try queued(rig)
            await rig.processor.run()
            XCTAssertTrue(rig.sessions.sent.all.isEmpty)
            XCTAssertTrue(rig.results.all.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
        }
    }

    func testAnEmptyTranscriptDeletesTheAudioAndTellsTheWatch() async throws {
        let rig = rig(transcriber: FakeTranscriber(text: .success("  \n ")))
        let id = try queued(rig)
        await rig.processor.run()
        XCTAssertTrue(rig.sessions.sent.all.isEmpty)
        XCTAssertEqual(rig.results.all, [RecordingResult(id: id, outcome: .empty)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
    }

    func testARecordingNeverGoesToAnInboxWaitingOnACardOrOneThatCouldNotBeChecked() async throws {
        for pending in [true, nil] as [Bool?] {
            let sessions = FakeSessions()
            sessions.pending = pending
            let rig = rig(sessions: sessions)
            let id = try queued(rig)
            await rig.processor.run()
            XCTAssertTrue(sessions.sent.all.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
            sessions.pending = false
            await rig.processor.run()
            XCTAssertEqual(sessions.sent.all, ["buy milk"], "it goes once the card is answered")
        }
    }

    func testARecordingTheServerRefusedBeforeRunningItOrCouldNotBeSentIsKeptAndSentAgain() async throws {
        let sessions = FakeSessions()
        let rig = rig(sessions: sessions)
        let id = try queued(rig)
        for failure in [GhostShellError.signedOut, .unreachable, .server(status: 500), .refused(status: 409, message: "Busy")] {
            sessions.failure = failure
            await rig.processor.run()
            XCTAssertTrue(rig.results.all.isEmpty, "\(failure)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path), "\(failure)")
        }
        XCTAssertTrue(rig.gone.all.isEmpty)
        sessions.failure = nil
        await rig.processor.run()
        XCTAssertEqual(rig.results.all.map(\.outcome), [.delivered])
    }

    func testARequestThatMayHaveRunButGotNoAnswerCountsAsSentAndIsNeverSentAgain() async throws {
        let sessions = FakeSessions()
        sessions.failure = NoReply()
        let rig = rig(sessions: sessions)
        let id = try queued(rig)
        await rig.processor.run()
        XCTAssertEqual(rig.results.all, [RecordingResult(id: id, outcome: .delivered, inbox: "Inbox")])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
        XCTAssertTrue(rig.queue.entries.isEmpty)
        // The same recording arriving again is confirmed from the ledger and nothing goes to the server.
        sessions.failure = nil
        _ = rig.queue.adopt(try file(), id: id)
        await rig.processor.run()
        XCTAssertTrue(sessions.sent.all.isEmpty)
        XCTAssertEqual(rig.results.all.map(\.outcome), [.delivered, .delivered])
    }

    func testAnInboxTheServerNoLongerHasIsReportedAndEveryRecordingIsKept() async throws {
        for gone in [GhostShellError.refused(status: 404, message: "No session with that id on this Mac."), .server(status: 404), .server(status: 410)] {
            let sessions = FakeSessions()
            sessions.failure = gone
            let rig = rig(sessions: sessions)
            let ids = [try queued(rig), try queued(rig)]
            await rig.processor.run()
            XCTAssertEqual(rig.gone.all, ["inbox"], "\(gone)")
            XCTAssertTrue(rig.results.all.isEmpty, "\(gone)")
            for id in ids { XCTAssertTrue(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path), "\(gone)") }
        }
    }

    func testOnlyAFailureAfterTheRequestWentOutReadsAsNoReply() async throws {
        let address = ServerAddress("https://ghost.example.com")!
        let store = MemoryTokenStore()
        await store.save(String(repeating: "ab12", count: 16), for: address)
        let sessions = ClientRecordingSessions { GhostShellClient(address: address, store: store, protocols: [SendStub.self]) }
        defer { (SendStub.failure, SendStub.status, SendStub.body) = (nil, 200, "{}") }
        for code in [URLError.Code.timedOut, .networkConnectionLost] {
            SendStub.failure = code
            do { try await sessions.send("hi", to: "s1"); XCTFail("sent") } catch { XCTAssertEqual(error as? NoReply, NoReply(), "\(code)") }
        }
        for code in [URLError.Code.notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed] {
            SendStub.failure = code
            do { try await sessions.send("hi", to: "s1"); XCTFail("sent") } catch { XCTAssertEqual(error as? GhostShellError, .unreachable, "\(code)") }
        }
        SendStub.failure = nil
        (SendStub.status, SendStub.body) = (404, #"{"error":"No session with that id on this Mac."}"#)
        do { try await sessions.send("hi", to: "s1"); XCTFail("sent") } catch {
            XCTAssertEqual(error as? GhostShellError, .refused(status: 404, message: "No session with that id on this Mac."))
        }
    }

    func testTheWordsAreCutAtTheLimit() async throws {
        let rig = rig(transcriber: FakeTranscriber(text: .success(String(repeating: "a", count: WatchRelay.maxRecordingCharacters + 500))))
        _ = try queued(rig)
        await rig.processor.run()
        XCTAssertEqual(rig.sessions.sent.all.first?.count, WatchRelay.maxRecordingCharacters)
    }

    func testARecordingTheRecogniserKeepsFailingOnIsGivenUpAndTheWatchIsTold() async throws {
        struct Broken: Error {}
        let rig = rig(transcriber: FakeTranscriber(text: .failure(Broken())))
        let id = try queued(rig)
        for _ in 0..<3 { await rig.processor.run() }
        XCTAssertEqual(rig.results.all, [RecordingResult(id: id, outcome: .failed)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.queue.url(for: id).path))
    }

    func testAnEmptyRecordingIsTidiedWhateverIsQueuedBesideIt() async throws {
        let rig = rig(transcriber: FakeTranscriber(text: .success("")))
        let first = try queued(rig)
        let second = try queued(rig)
        await rig.processor.run()
        XCTAssertEqual(Set(rig.results.all.map(\.id)), [first, second])
    }

    func testAHoldingRecordingStopsTheOnesBehindItAndTheyGoInOrderOnceItClears() async throws {
        let sessions = FakeSessions()
        sessions.failure = GhostShellError.unreachable
        let rig = rig(sessions: sessions)
        let first = try queued(rig)
        let second = try queued(rig)
        await rig.processor.run()
        XCTAssertTrue(rig.results.all.isEmpty)
        XCTAssertEqual(sessions.sent.all.count, 0)
        sessions.failure = nil
        await rig.processor.run()
        XCTAssertEqual(rig.results.all.map(\.id), [first, second])
    }

    // MARK: The watch's flow

    @MainActor private final class FakeEngine: RecordingEngine {
        var micAllowed: Bool?
        var grants = true
        var starts: [URL] = []
        var stops = 0
        var discards = 0
        init(micAllowed: Bool? = true) { self.micAllowed = micAllowed }
        func requestMic() async -> Bool { micAllowed = grants; return grants }
        func start(to url: URL) throws { starts.append(url); try Data([1, 2, 3]).write(to: url) }
        func stop() { stops += 1 }
        func discard() { discards += 1; if let url = starts.last { try? FileManager.default.removeItem(at: url) } }
    }

    private final class FakeTransport: RecordingTransport, @unchecked Sendable {
        var isReachable = true
        var accepts = true
        var sent: [String] = []
        var cancelled: [String] = []
        var queued: Set<String> = []
        func send(file: URL, id: String) -> Bool { if accepts { sent.append(id); queued.insert(id) }; return accepts }
        func cancel(id: String) { cancelled.append(id); queued.remove(id) }
        func outstanding() -> Set<String> { queued }
    }

    @MainActor private final class Clock { var date = Date(timeIntervalSince1970: 1_000_000) }

    @MainActor private struct Watch {
        let flow: RecordingFlow
        let engine: FakeEngine
        let transport: FakeTransport
        let box: WatchRecordingBox
        let clock: Clock
    }

    @MainActor private func watch(micAllowed: Bool? = true, context: WatchContext? = WatchContext(inbox: RecordingInbox(id: "inbox", title: "Inbox"), speechReady: true)) -> Watch {
        let engine = FakeEngine(micAllowed: micAllowed)
        let transport = FakeTransport()
        let store = MemoryStore()
        let box = WatchRecordingBox(store: store, directory: folder.appendingPathComponent("Watch"))
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("Watch"), withIntermediateDirectories: true)
        let clock = Clock()
        let flow = RecordingFlow(engine: engine, transport: transport, box: box, store: store, clock: { clock.date })
        if let context { flow.handle(.context(context)) }
        return Watch(flow: flow, engine: engine, transport: transport, box: box, clock: clock)
    }

    @MainActor private func advance(_ watch: Watch, _ seconds: Double) {
        watch.clock.date = watch.clock.date.addingTimeInterval(seconds)
        watch.flow.tick()
    }

    @MainActor func testOpeningTheAppStartsRecordingAndASecondOpenDoesNotStartAnother() async {
        let watch = watch()
        await watch.flow.begin()
        guard case .recording = watch.flow.screen else { return XCTFail("\(watch.flow.screen)") }
        await watch.flow.begin()
        XCTAssertEqual(watch.engine.starts.count, 1)
    }

    @MainActor func testDoneStartsTheCountdownAndNothingIsSentUntilItEnds() async {
        let watch = watch()
        await watch.flow.begin()
        advance(watch, 12)
        watch.flow.done()
        guard case .countdown = watch.flow.screen else { return XCTFail("\(watch.flow.screen)") }
        advance(watch, 3)
        XCTAssertTrue(watch.transport.sent.isEmpty)
        advance(watch, 1.5)
        XCTAssertEqual(watch.transport.sent.count, 1)
        XCTAssertEqual(watch.flow.screen, .notice(.sent("Inbox")))
        XCTAssertEqual(watch.flow.kept.first?.seconds, 12)
        XCTAssertTrue(FileManager.default.fileExists(atPath: watch.box.url(for: watch.transport.sent[0]).path))
    }

    @MainActor func testUndoDeletesTheFileAndNothingIsEverSent() async {
        let watch = watch()
        await watch.flow.begin()
        watch.flow.done()
        let file = watch.engine.starts[0]
        watch.flow.undo()
        advance(watch, 60)
        XCTAssertTrue(watch.transport.sent.isEmpty)
        XCTAssertTrue(watch.flow.kept.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(watch.flow.screen, .notice(.cancelled))
    }

    @MainActor func testCancelWhileRecordingDeletesTheFileAndSendsNothing() async {
        let watch = watch()
        await watch.flow.begin()
        let file = watch.engine.starts[0]
        watch.flow.cancel()
        advance(watch, 60)
        XCTAssertTrue(watch.transport.sent.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(watch.flow.screen, .notice(.cancelled))
    }

    @MainActor func testLeavingTheScreenMidCountdownCommitsAndLeavingMidRecordingDoesNot() async {
        let watch = watch()
        await watch.flow.begin()
        watch.flow.enteredBackground()
        XCTAssertTrue(watch.transport.sent.isEmpty)
        guard case .recording = watch.flow.screen else { return XCTFail("\(watch.flow.screen)") }
        watch.flow.done()
        watch.flow.enteredBackground()
        XCTAssertEqual(watch.transport.sent.count, 1)
        watch.flow.enteredBackground()
        XCTAssertEqual(watch.transport.sent.count, 1)
    }

    @MainActor func testARecordingStopsAtThreeMinutes() async {
        let watch = watch()
        await watch.flow.begin()
        advance(watch, Double(WatchRelay.maxRecordingSeconds) - 1)
        guard case .recording = watch.flow.screen else { return XCTFail("\(watch.flow.screen)") }
        advance(watch, 1)
        guard case .countdown = watch.flow.screen else { return XCTFail("\(watch.flow.screen)") }
        XCTAssertEqual(watch.engine.stops, 1)
    }

    @MainActor func testAnUnreachablePhoneSaysTheRecordingIsKept() async {
        let watch = watch()
        watch.transport.isReachable = false
        await watch.flow.begin()
        watch.flow.done()
        advance(watch, 5)
        XCTAssertEqual(watch.flow.screen, .notice(.kept))
        XCTAssertEqual(watch.flow.kept.count, 1)
    }

    @MainActor func testTheRecordingStaysUntilTheIPhoneSaysItIsDoneThenTheFileGoes() async {
        let watch = watch()
        await watch.flow.begin()
        watch.flow.done()
        advance(watch, 5)
        let id = watch.transport.sent[0]
        watch.flow.handle(.transferred(id: id))
        XCTAssertEqual(watch.flow.kept.first?.transferred, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: watch.box.url(for: id).path))
        watch.flow.handle(.result(RecordingResult(id: id, outcome: .delivered, inbox: "Inbox")))
        XCTAssertTrue(watch.flow.kept.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: watch.box.url(for: id).path))
        XCTAssertEqual(watch.flow.screen, .notice(.sent("Inbox")))
    }

    @MainActor func testAnEmptyResultSaysSoAndAFailedOneSaysItCouldNotBeRead() async {
        for (outcome, notice) in [(RecordingResult.Outcome.empty, RecordingFlow.Notice.empty), (.failed, .unreadable)] {
            let watch = watch()
            await watch.flow.begin()
            watch.flow.done()
            advance(watch, 5)
            watch.flow.handle(.result(RecordingResult(id: watch.transport.sent[0], outcome: outcome)))
            XCTAssertEqual(watch.flow.screen, .notice(notice))
        }
    }

    @MainActor func testARecordingCanBeTakenBackOnlyBeforeTheIPhoneHasIt() async {
        let watch = watch()
        await watch.flow.begin()
        watch.flow.done()
        advance(watch, 5)
        let id = watch.transport.sent[0]
        watch.flow.discard(id)
        XCTAssertEqual(watch.transport.cancelled, [id])
        XCTAssertTrue(watch.flow.kept.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: watch.box.url(for: id).path))

        await watch.flow.begin()
        watch.flow.done()
        advance(watch, 5)
        let second = watch.transport.sent[1]
        watch.flow.handle(.transferred(id: second))
        watch.flow.discard(second)
        XCTAssertEqual(watch.flow.kept.count, 1)
    }

    @MainActor func testARecordingTheLinkNeverQueuedIsSentWhenTheLinkIsActive() async {
        let watch = watch()
        watch.transport.accepts = false
        await watch.flow.begin()
        watch.flow.done()
        advance(watch, 5)
        XCTAssertTrue(watch.transport.sent.isEmpty)
        watch.transport.accepts = true
        watch.flow.handle(.activated)
        XCTAssertEqual(watch.transport.sent.count, 1)
        watch.flow.handle(.activated)
        XCTAssertEqual(watch.transport.sent.count, 1, "one already queued is not queued again")
    }

    @MainActor func testWithoutAnInboxTheWatchSaysSoAndDoesNotRecord() async {
        let watch = watch(context: WatchContext(inbox: nil, speechReady: true))
        await watch.flow.begin()
        XCTAssertEqual(watch.flow.screen, .noInbox)
        XCTAssertTrue(watch.engine.starts.isEmpty)
        let never = self.watch(context: nil)
        await never.flow.begin()
        XCTAssertEqual(never.flow.screen, .noInbox)
    }

    @MainActor func testWhenTheIPhoneCannotHearSpeechTheWatchSaysSo() async {
        let watch = watch(context: WatchContext(inbox: RecordingInbox(id: "inbox", title: "Inbox"), speechReady: false))
        await watch.flow.begin()
        XCTAssertEqual(watch.flow.screen, .speechOff)
        XCTAssertTrue(watch.engine.starts.isEmpty)
    }

    @MainActor func testARefusedMicrophoneIsSaidPlainlyAndAskingIsDoneOnce() async {
        let refused = watch(micAllowed: false)
        await refused.flow.begin()
        XCTAssertEqual(refused.flow.screen, .micRefused)
        XCTAssertTrue(refused.engine.starts.isEmpty)
        let asked = watch(micAllowed: nil)
        asked.engine.grants = false
        await asked.flow.begin()
        XCTAssertEqual(asked.flow.screen, .micRefused)
        let granted = watch(micAllowed: nil)
        await granted.flow.begin()
        guard case .recording = granted.flow.screen else { return XCTFail("\(granted.flow.screen)") }
    }

    @MainActor func testAnInboxWaitingOnACardBlocksRecordingUntilItIsAnswered() async {
        let watch = watch()
        let inbox = RecordingInbox(id: "inbox", title: "Inbox")
        watch.flow.noteWaiting([WatchRow(id: "inbox", title: "Inbox", dot: .awaiting, line: "")])
        await watch.flow.begin()
        XCTAssertEqual(watch.flow.screen, .inboxWaiting(inbox))
        XCTAssertTrue(watch.engine.starts.isEmpty)
        watch.flow.noteWaiting([WatchRow(id: "other", title: "Other", dot: .awaiting, line: "")])
        await watch.flow.begin()
        guard case .recording = watch.flow.screen else { return XCTFail("\(watch.flow.screen)") }
    }

    @MainActor func testTheContextIsKeptForTheNextLaunch() async {
        let store = MemoryStore()
        let context = WatchContext(inbox: RecordingInbox(id: "inbox", title: "Inbox"), speechReady: true)
        let first = RecordingFlow(engine: FakeEngine(), transport: FakeTransport(), box: WatchRecordingBox(store: store, directory: folder), store: store)
        first.handle(.context(context))
        let second = RecordingFlow(engine: FakeEngine(), transport: FakeTransport(), box: WatchRecordingBox(store: store, directory: folder), store: store)
        XCTAssertEqual(second.context, context)
    }

    @MainActor func testAFileLeftByALaunchThatEndedMidRecordingIsSweptAtTheNextStart() async throws {
        let watch = watch()
        let stray = watch.box.url(for: UUID().uuidString)
        try Data([1]).write(to: stray)
        await watch.flow.begin()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stray.path))
    }
}
