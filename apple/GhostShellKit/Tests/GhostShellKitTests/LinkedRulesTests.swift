import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// Answers from a closure that sees the JSON body, and records what was asked. Nothing here reaches a network or a real server.
private final class LinkedStub: URLProtocol, @unchecked Sendable {
    typealias Reply = @Sendable (URLRequest, [String: Any]) -> (status: Int, body: String)
    nonisolated(unsafe) static var reply: Reply = { _, _ in (200, "{}") }
    nonisolated(unsafe) static var seen: [(path: String, body: Data)] = []
    private static let lock = NSLock()

    static func reset(_ reply: @escaping Reply) {
        lock.lock(); defer { lock.unlock() }
        self.reply = reply
        seen = []
    }
    static func bodies(of path: String) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return seen.filter { $0.path == path }.map { json($0.body) }
    }
    private static func json(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 1024); if n <= 0 { break }; body.append(buffer, count: n) }
        }
        Self.lock.lock()
        Self.seen.append((request.url?.path ?? "", body))
        let answer = Self.reply
        Self.lock.unlock()
        let result = answer(request, Self.json(body))
        let response = HTTPURLResponse(url: request.url!, statusCode: result.status, httpVersion: nil, headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private let offlineRefusal = #"{"error":"Studio laptop is offline.","offline":{"computer":"Studio laptop","folder":"/Users/sam/Projects/app"}}"#
private let farCard = #"{"requestId":"r1","tool":"Bash","remote":{"url":"https://claude.ai/code/session_1","computer":"Studio laptop"},"answering":true}"#

private func linkedClient() async -> GhostShellClient {
    let server = ServerAddress("https://ghost.example.com")!
    let store = MemoryTokenStore()
    await store.save(String(repeating: "ab12", count: 16), for: server)
    return GhostShellClient(address: server, store: store, protocols: [LinkedStub.self])
}

final class LinkedRulesTests: XCTestCase {
    private let studio = LinkedComputer(id: "c1", name: "Studio laptop", folder: #"C:\Users\sam\Projects\app"#)
    private let address = "https://claude.ai/code/session_1"

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

    private func host(waits: String? = nil, cards: Bool = true) -> RemoteHost {
        RemoteHost(url: address, computer: "Studio laptop", waits: waits, cards: cards)
    }

    private func away(_ id: String = "r") -> SessionRow { SessionRow(id: id, title: id, remote: host()) }
    private func waiting(_ id: String = "w") -> SessionRow { SessionRow(id: id, title: id, state: .waiting, remote: host(waits: "Bash")) }

    // MARK: Decoding

    func testARowAProjectAndTheFeatureDecodeWhatTheServerSends() throws {
        let row = try decode(SessionRow.self, #"{"id":"s","remote":{"url":"https://claude.ai/code/session_1","computer":"Studio laptop","waits":"Bash","cards":false}}"#)
        XCTAssertEqual(row.remote, host(waits: "Bash", cards: false))
        let project = try decode(SessionProject.self, #"{"id":"p","name":"App","runsOn":{"id":"c1","name":"Studio laptop","folder":"/w","account":"work"}}"#)
        XCTAssertEqual(project.runsOn, LinkedComputer(id: "c1", name: "Studio laptop", folder: "/w", account: "work"))
        XCTAssertNil(try decode(SessionProject.self, #"{"id":"p","name":"App","runsOn":7}"#).runsOn)
        XCTAssertTrue(try decode(SessionFeatures.self, #"{"linkedComputers":true}"#).linkedComputers)
        XCTAssertFalse(try decode(SessionFeatures.self, "{}").linkedComputers)
        XCTAssertNil(try decode(SessionRow.self, #"{"id":"s"}"#).remote)
    }

    // MARK: Rows and groups

    func testARowOpensTheBrowserOnlyWhileNothingWaits() {
        XCTAssertEqual(LinkedRules.browser(away())?.absoluteString, address)
        XCTAssertNil(LinkedRules.browser(waiting()))
        XCTAssertNil(LinkedRules.browser(SessionRow(id: "a")))
        XCTAssertNil(LinkedRules.browser(SessionRow(id: "a", remote: RemoteHost(url: "file:///etc/hosts", computer: "Studio laptop"))))
    }

    func testAnAwayRowsHoverTextLeavesOutTheFolderAndState() {
        let row = SessionRow(id: "r", cwd: "/work/app", branch: "main", state: .working, remote: host())
        XCTAssertEqual(SidebarOutline.tooltip(row, home: "/Users/sam"), "")
    }

    func testASessionOnAnotherComputerIsListedApartUntilItWaits() {
        XCTAssertEqual(GroupRules.bucket(of: away()), .elsewhere)
        XCTAssertEqual(GroupRules.bucket(of: waiting()), .needs)
        XCTAssertEqual(GroupBucket.elsewhere.label, "On another computer")
        XCTAssertEqual(GroupBucket.shown.last, .elsewhere)
        XCTAssertEqual(GroupRules.pill(away()).label, "Runs on Studio laptop")
        XCTAssertEqual(GroupRules.pill(waiting()).label, "Waiting on you · Studio laptop")
        XCTAssertNil(GroupRules.nextStep(away(), heard: SessionSummary(), pull: nil))
        XCTAssertFalse(GroupRules.isRunning(waiting()))
        XCTAssertFalse(OrganiseRules.isRunning(waiting()))
        XCTAssertEqual(GroupRules.rollupLine(GroupRules.tally([away(), waiting()])), "2 sub sessions, 1 waiting on you, 1 on another computer")
    }

    func testAChipNamesTheComputerInPlaceOfTheFolderAndModel() {
        XCTAssertEqual(GroupRules.chipStartsIn(folder: "/w", home: "", model: "claude-opus-5-5", effort: "high", computer: "Studio laptop"), "Starts on Studio laptop")
        XCTAssertEqual(GroupRules.chipStartsIn(folder: "/w", home: "", model: nil, effort: nil, computer: "Studio laptop", started: true), "Started on Studio laptop")
    }

    // MARK: The panel, the draft and the menu

    func testThePanelsWordsFollowWhereCardsAreAnswered() {
        XCTAssertEqual(LinkedRules.elsewhereTitle(host()), "This session runs on Studio laptop")
        XCTAssertEqual(LinkedRules.elsewhereDescription(host()), "Read it and reply to it on claude.ai.")
        XCTAssertEqual(LinkedRules.elsewhereDescription(host(cards: false)), "Read it, reply to it and answer its prompts on claude.ai.")
        XCTAssertTrue(LinkedRules.elsewhereShort(windowHeight: 768, docked: true))
        XCTAssertFalse(LinkedRules.elsewhereShort(windowHeight: 769, docked: true))
        XCTAssertFalse(LinkedRules.elsewhereShort(windowHeight: 420, docked: false))
    }

    func testADraftTakesTheComputerOfItsGroupsProjectOrItsParents() {
        let parent = SessionRow(id: "p")
        let index = SessionIndex(projects: [SessionProject(id: "pr", name: "App", runsOn: studio)],
                                 groups: [SessionGroup(id: "g", name: "Work", project: "pr", sessions: [parent])],
                                 ungrouped: [SessionRow(id: "kid", parent: "p")])
        XCTAssertEqual(LinkedRules.draftComputer(index, group: "g", parent: nil), studio)
        XCTAssertEqual(LinkedRules.draftComputer(index, group: nil, parent: "kid"), studio)
        XCTAssertNil(LinkedRules.draftComputer(index, group: nil, parent: nil))
        XCTAssertNil(LinkedRules.draftComputer(index, group: "other", parent: "p"))
        XCTAssertEqual(LinkedRules.startsOn(studio), #"Starts on Studio laptop in C:\Users\sam\Projects\app"#)
    }

    func testRunsOnListsThisMacTheOnlineComputersAndAMissingLinkedOne() {
        let spare = LinkedComputer(id: "c2", name: "Spare desktop", folder: "/w")
        let looking = LinkedRules.runsOnItems(linked: studio, list: nil)
        XCTAssertEqual(looking.map(\.label), ["This Mac", "Studio laptop"])
        XCTAssertEqual(looking.map(\.value), [nil, nil])
        let items = LinkedRules.runsOnItems(linked: studio, list: ComputerList(computers: [spare]))
        XCTAssertEqual(items.map(\.label), ["This Mac", "Spare desktop", "Studio laptop"])
        XCTAssertEqual(items.map(\.value), [nil, "/w", "Offline"])
        XCTAssertEqual(items.map(\.checked), [false, false, true])
        XCTAssertEqual(LinkedRules.runsOnItems(linked: nil, list: ComputerList()).map(\.checked), [true])
    }

    func testRunsOnNotesSayWhatTheAskFound() {
        XCTAssertEqual(LinkedRules.runsOnNotes(nil), ["Looking for computers"])
        XCTAssertEqual(LinkedRules.runsOnNotes(ComputerList()), ["No computer is online. Run claude remote-control on one."])
        XCTAssertEqual(LinkedRules.runsOnNotes(ComputerList(computers: [studio])), [])
        XCTAssertEqual(LinkedRules.runsOnNotes(ComputerList(failed: [.init(account: "Work", error: "Signed out."), .init(error: "Timed out.")])), ["Work: Signed out.", "Timed out."])
    }

    // MARK: The offline question

    private func offline(folder: String = "/Users/sam/Projects/app", card: Bool = false, cannot: String? = nil) -> OfflineStart {
        OfflineStart(computer: "Studio laptop", folder: folder, accountCard: card ? ChipAccountCard(account: "main") : nil, cannot: cannot)
    }

    func testTheQuestionOffersThisMacInThePagesWords() {
        let asked = LinkedRules.offlineQuestion(offline(), changed: false, accounts: nil, home: "/Users/sam")
        XCTAssertEqual(asked.heading, "Studio laptop is offline")
        XCTAssertEqual(asked.detail, "Nothing was started. Start this session on this Mac instead, in ~/Projects/app?")
        XCTAssertEqual(asked.action, "Start on this Mac")
        XCTAssertNil(asked.account)
        XCTAssertEqual(LinkedRules.offlineQuestion(offline(folder: "/Users/sam"), changed: true, accounts: nil, home: "/Users/sam").detail,
                       "The folder or account changed, so nothing was started. Start this session on this Mac instead, in your home folder?")
    }

    func testTheQuestionNamesTheAccountOrSaysWhyThisMacCannot() throws {
        let accounts = try decode([Account].self, #"[{"id":"main","name":"Main"},{"id":"work","name":"Work"}]"#)
        let asked = LinkedRules.offlineQuestion(offline(card: true), changed: false, accounts: accounts, home: "/Users/sam")
        XCTAssertEqual(asked.detail, "Nothing was started. Start this session on this Mac instead, in ~/Projects/app? Starts on Main, the active account.")
        XCTAssertEqual(asked.account, ChipAccountPost(account: nil, confirmAccount: "main"))

        var out = accounts
        out[0].signedOut = true
        let refused = LinkedRules.offlineQuestion(offline(card: true), changed: false, accounts: out, home: nil)
        XCTAssertEqual(refused.detail, "Nothing was started, and it can't start on this Mac. Main is signed out. Sign it in first.")
        XCTAssertNil(refused.action)

        let gone = LinkedRules.offlineQuestion(offline(cannot: "The folder is gone."), changed: true, accounts: nil, home: nil)
        XCTAssertEqual(gone.detail, "Nothing was started, and it can't start on this Mac. The folder is gone.")
        XCTAssertNil(gone.action)
    }

    // MARK: Starts

    func testAStartSaysWhereItRunsAndTheRetrySaysWhatTheQuestionShowed() async throws {
        LinkedStub.reset { _, _ in (200, #"{"id":"n"}"#) }
        let client = await linkedClient()
        let message = OutgoingMessage(text: "go")
        _ = try await client.startSession(NewSessionRequest(cwd: "/w", message: message))
        _ = try await client.startSession(NewSessionRequest(cwd: "/w", message: message, on: .mac))
        _ = try await client.startSession(NewSessionRequest(cwd: "/w", message: message, on: .computer("Studio laptop"), here: true, confirmCwd: "/w", confirmAccount: "main"))
        let sent = LinkedStub.bodies(of: "/api/new")
        XCTAssertNil(sent[0]["confirmComputer"], "a server that predates this hears nothing new")
        XCTAssertNil(sent[0]["here"])
        XCTAssertTrue(sent[1]["confirmComputer"] is NSNull, "this Mac is an explicit null")
        XCTAssertEqual(sent[2]["confirmComputer"] as? String, "Studio laptop")
        XCTAssertEqual(sent[2]["here"] as? Bool, true)
        XCTAssertEqual(sent[2]["confirmCwd"] as? String, "/w")
        XCTAssertEqual(sent[2]["confirmAccount"] as? String, "main")
    }

    func testAChipStartSaysWhereItRuns() async throws {
        LinkedStub.reset { _, _ in (200, #"{"id":"n"}"#) }
        let client = await linkedClient()
        var request = ChipRequest(sessionID: "s", toolUseID: "t", title: "T", tldr: "x", prompt: "do it", cwd: nil, folder: "/w", on: .computer("Studio laptop"))
        _ = try await client.startChip(request)
        (request.on, request.here) = (.mac, true)
        _ = try await client.startChip(request)
        let sent = LinkedStub.bodies(of: "/api/chips/start")
        XCTAssertEqual(sent[0]["confirmComputer"] as? String, "Studio laptop")
        XCTAssertNil(sent[0]["here"])
        XCTAssertTrue(sent[1]["confirmComputer"] is NSNull)
        XCTAssertEqual(sent[1]["here"] as? Bool, true)
    }

    func testARefusedStartSaysWhetherToAskOrToRedraw() async throws {
        let client = await linkedClient()
        let request = NewSessionRequest(cwd: "/w", message: OutgoingMessage(text: "go"), on: .computer("Studio laptop"))
        LinkedStub.reset { _, _ in (409, offlineRefusal) }
        do { _ = try await client.startSession(request); XCTFail("should refuse") } catch let refusal as StartRefusal {
            XCTAssertEqual(refusal.offline?.folder, "/Users/sam/Projects/app")
            XCTAssertFalse(refusal.moved)
        }
        LinkedStub.reset { _, _ in (409, #"{"error":"The project moved.","moved":true}"#) }
        do { _ = try await client.startSession(request); XCTFail("should refuse") } catch let refusal as StartRefusal {
            XCTAssertTrue(refusal.moved)
            XCTAssertEqual(refusal.message, "The project moved.")
        }
        LinkedStub.reset { _, _ in (409, #"{"error":"Busy."}"#) }
        do { _ = try await client.startSession(request); XCTFail("should refuse") } catch {
            XCTAssertTrue(error is GhostShellError)
        }
    }

    @MainActor
    func testAnOfflineDraftKeepsItsMessageAndStartsHereWhenAsked() async throws {
        LinkedStub.reset { request, body in
            if request.url?.path != "/api/new" { return (404, "{}") }
            return body["here"] as? Bool == true ? (200, #"{"id":"n"}"#) : (409, offlineRefusal)
        }
        let linked = studio
        var started: [String] = []
        let model = ComposerModel.newSession(client: await linkedClient(), group: nil, linked: { _, _ in linked }, refreshIndex: {}) { started.append($0) }
        model.folder = "/elsewhere"
        model.text = "go"
        await model.send()
        XCTAssertEqual(model.text, "go")
        let question = try XCTUnwrap(model.offline)
        await model.send(here: question)
        XCTAssertEqual(started, ["n"])
        let sent = LinkedStub.bodies(of: "/api/new")
        XCTAssertEqual(sent.count, 2)
        XCTAssertNil(sent[0]["mode"], "a linked computer takes none of the picks")
        XCTAssertEqual(sent[1]["cwd"] as? String, "/Users/sam/Projects/app")
        XCTAssertEqual(sent[1]["confirmCwd"] as? String, "/Users/sam/Projects/app")
        XCTAssertEqual(sent[1]["confirmComputer"] as? String, "Studio laptop")
    }

    // MARK: Computers

    func testThisMacIsPostedAsAnExplicitNull() async throws {
        LinkedStub.reset { _, _ in (200, #"{"computers":[{"id":"c1","name":"Studio laptop","folder":"/w"}],"failed":[{"account":"Work","error":"Signed out."}]}"#) }
        let client = await linkedClient()
        let list = try await client.computers()
        XCTAssertEqual(list.computers.map(\.name), ["Studio laptop"])
        XCTAssertEqual(list.failed, [.init(account: "Work", error: "Signed out.")])
        try await client.setRunsOn(project: "p1", computer: nil)
        let sent = try XCTUnwrap(LinkedStub.bodies(of: "/api/layout/runs-on").first)
        XCTAssertEqual(sent["id"] as? String, "p1")
        XCTAssertTrue(sent["computer"] is NSNull)
    }

    // MARK: Cards

    func testACardsLinesAndLinkFollowItsState() {
        func card(cut: Bool = false, answering: Bool = false, unreachable: Bool = false, remote: RemoteHost?) -> PendingApproval {
            PendingApproval(requestID: "r", tool: "Bash", remote: remote, cut: cut, answering: answering, unreachable: unreachable)
        }
        XCTAssertEqual(LinkedRules.farNotes(card(remote: host())), [])
        XCTAssertNil(LinkedRules.farLink(card(remote: host())))
        XCTAssertEqual(LinkedRules.farNotes(card(answering: true, remote: host())), ["Your answer is on its way to Studio laptop."])
        XCTAssertNil(LinkedRules.farLink(card(answering: true, remote: host())))
        XCTAssertEqual(LinkedRules.farNotes(card(cut: true, unreachable: true, remote: host())), ["This is too long to show in full.", "GhostShell could not reach the session on Studio laptop."])
        XCTAssertEqual(LinkedRules.farLink(card(cut: true, remote: host()))?.absoluteString, address)
        XCTAssertEqual(LinkedRules.farNotes(card(cut: true, remote: nil)), [])
    }

    func testAnAnswerCarriedToAnotherComputerReturnsTheCardAsItStands() async throws {
        LinkedStub.reset { _, _ in (200, #"{"pending":[\#(farCard)]}"#) }
        let outcome = try await linkedClient().decide(sessionID: "abc", requestID: "r1", .allow)
        guard case .sent(let card) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(card.answering)
        XCTAssertEqual(card.remote?.computer, "Studio laptop")
    }

    func testALinkedCardSentAgainKeepsItsPlace() throws {
        let card = try decode(PendingApproval.self, farCard)
        var status = ChatStatus(pending: [PendingApproval(requestID: "r1", tool: "Bash", remote: host()), PendingApproval(requestID: "r2", tool: "Bash")])
        status.apply(.approval(card))
        XCTAssertEqual(status.pending.map(\.requestID), ["r1", "r2"])
        XCTAssertTrue(status.pending[0].answering)
    }
}
