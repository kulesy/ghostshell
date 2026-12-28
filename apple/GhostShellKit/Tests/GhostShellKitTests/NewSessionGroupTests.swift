import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

@MainActor
final class Failures { var said: [String] = [] }

@MainActor
final class NewSessionGroupTests: XCTestCase {
    private func body(startingIn groups: [String?]) async throws -> [[String: Any]] {
        let address = ServerAddress("https://ghost.example.com")!
        let store = MemoryTokenStore()
        await store.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: store, protocols: [Stub.self])
        Stub.reset { _ in (200, [:], #"{"id":"new-1"}"#, nil) }
        let model = ComposerModel.newSession(client: client, group: groups[0], refreshIndex: {}, started: { _ in })
        model.folder = "/work"
        var sent: [[String: Any]] = []
        for group in groups {
            model.group = group
            model.text = "go"
            await model.send()
            let request = try XCTUnwrap(Stub.requests().last)
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 1024); if n <= 0 { break }; data.append(buffer, count: n) }
            }
            sent.append(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))
        }
        return sent
    }

    func testTheGroupOfAScreenShownAgainIsTheOneThatIsSent() async throws {
        let sent = try await body(startingIn: [nil, "cg-1", nil])
        XCTAssertNil(sent[0]["group"])
        XCTAssertEqual(sent[1]["group"] as? String, "cg-1")
        XCTAssertNil(sent[2]["group"])
    }

    func testPinnedStartsLooseThenPinsAndReportsAFailedPin() async throws {
        let address = ServerAddress("https://ghost.example.com")!
        let store = MemoryTokenStore()
        await store.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: store, protocols: [Stub.self])
        Stub.reset { request in
            request.url?.path.hasSuffix("/layout/pin") == true ? (400, [:], #"{"error":"No such session."}"#, nil) : (200, [:], #"{"id":"new-1"}"#, nil)
        }
        let failures = Failures()
        let model = ComposerModel.newSession(client: client, group: "pinned", refreshIndex: {}, notPinned: { failures.said.append($0) }, started: { _ in })
        model.folder = "/work"
        model.text = "go"
        await model.send()
        let paths = Stub.requests().compactMap { $0.url?.path }
        XCTAssertEqual(paths.filter { $0.hasSuffix("/api/new") }.count, 1)
        XCTAssertEqual(paths.filter { $0.hasSuffix("/api/layout/pin") }.count, 1)
        let made = try XCTUnwrap(Stub.requests().first { $0.url?.path.hasSuffix("/api/new") == true })
        var data = made.httpBody ?? Data()
        if let stream = made.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 1024); if n <= 0 { break }; data.append(buffer, count: n) }
        }
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(sent["group"], "Pinned is a section the server does not know as a group")
        XCTAssertEqual(failures.said, ["No such session."])
    }

    func testAServerThatDoesNotPinOnStartGetsTheGroupAfterwardsAsThePageSendsIt() async throws {
        let address = ServerAddress("https://ghost.example.com")!
        let store = MemoryTokenStore()
        await store.save(String(repeating: "ab12", count: 16), for: address)
        let client = GhostShellClient(address: address, store: store, protocols: [Stub.self])
        Stub.reset { request in
            request.url?.path.hasSuffix("/layout/move") == true ? (400, [:], #"{"error":"No such group."}"#, nil) : (200, [:], #"{"id":"new-1"}"#, nil)
        }
        let failures = Failures()
        let model = ComposerModel.newSession(client: client, group: "cg-1", joinsGroup: { false }, refreshIndex: {}, notGrouped: { failures.said.append($0) }, started: { _ in })
        model.folder = "/work"
        model.text = "go"
        await model.send()
        let made = try XCTUnwrap(Stub.requests().first { $0.url?.path.hasSuffix("/api/new") == true })
        var data = made.httpBody ?? Data()
        if let stream = made.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 1024); if n <= 0 { break }; data.append(buffer, count: n) }
        }
        XCTAssertNil((try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))["group"])
        XCTAssertEqual(Stub.requests().compactMap { $0.url?.path }.filter { $0.hasSuffix("/api/layout/move") }.count, 1)
        XCTAssertEqual(failures.said, ["No such group."])
    }
}
