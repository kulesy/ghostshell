import XCTest
@testable import GhostShellKit

/// The page reads a tool's input as a JavaScript object, so these cases are what `Object.entries` and `JSON.stringify` would list.
final class JSONOrderTests: XCTestCase {
    private func keys(_ json: String) throws -> [String] {
        guard case .object(let o)? = JSONOrder.parse(Data(json.utf8)) else { throw XCTSkip("not an object") }
        return o.keys
    }

    func testKeysComeOutInTheOrderTheyWereWritten() throws {
        XCTAssertEqual(try keys(#"{"zeta":1,"alpha":2,"mid":3}"#), ["zeta", "alpha", "mid"])
    }

    func testArrayIndexKeysComeFirstAscendingAndTheRestKeepTheirPlace() throws {
        XCTAssertEqual(try keys(#"{"b":1,"10":1,"2":1,"a":1,"01":1,"-1":1,"4294967295":1,"4294967294":1,"0":1}"#),
                       ["0", "2", "10", "4294967294", "b", "a", "01", "-1", "4294967295"])
    }

    func testARepeatedKeyKeepsItsFirstPlaceAndItsLastValue() throws {
        let value = try XCTUnwrap(JSONOrder.parse(Data(#"{"a":1,"b":2,"a":3}"#.utf8)))
        XCTAssertEqual(value.compact(), #"{"a":3,"b":2}"#)
    }

    func testAnEscapedKeyIsTheKeyItSpells() throws {
        let value = try XCTUnwrap(JSONOrder.parse(Data(#"{"\u0062":1,"a":2,"b":3,"q\"\\":4,"\ud83d\ude00":5,"\u0031":6}"#.utf8)))
        XCTAssertEqual(value.compact(), #"{"1":6,"b":3,"a":2,"q\"\\":4,"😀":5}"#)
    }

    func testNestedObjectsAndObjectsInArraysKeepTheirOrderToo() throws {
        let value = try XCTUnwrap(JSONOrder.parse(Data(#"{"z":{"y":1,"x":{"2":0,"1":0,"w":0}},"list":[{"d":1,"c":2}],"e":[]}"#.utf8)))
        XCTAssertEqual(value.compact(), #"{"z":{"y":1,"x":{"1":0,"2":0,"w":0}},"list":[{"d":1,"c":2}],"e":[]}"#)
        XCTAssertEqual(value.pretty(), """
        {
          "z": {
            "y": 1,
            "x": {
              "1": 0,
              "2": 0,
              "w": 0
            }
          },
          "list": [
            {
              "d": 1,
              "c": 2
            }
          ],
          "e": []
        }
        """)
    }

    func testValuesReadAsTheDecoderReadsThem() throws {
        let json = #"{"s":"a\nb é","n":-1.5e2,"t":true,"f":false,"z":null,"o":{}}"#
        XCTAssertEqual(JSONOrder.parse(Data(json.utf8)), try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func testBrokenTextGivesNothing() {
        for bad in [#"{"a":1"#, #"{"a" 1}"#, #"[1,]"#, #"{"a":"\x"}"#, #"{"a":1} x"#, ""] {
            XCTAssertNil(JSONOrder.parse(Data(bad.utf8)), bad)
        }
        XCTAssertNil(JSONOrder.parse(Data(String(repeating: "[", count: 300).utf8)))
    }

    // MARK: Through the decoder

    private let chrome = "mcp__claude-in-chrome__read_page"

    private func status(_ approvals: String) -> String { #"{"state":"waiting","pending":[\#(approvals)]}"# }

    private func approval(_ id: String, tool: String, input: String) -> String { #"{"requestId":"\#(id)","tool":"\#(tool)","input":\#(input)}"# }

    func testAnApprovalInASSEStatusKeepsItsInputOrder() throws {
        let text = status(approval("r1", tool: chrome, input: #"{"zeta":"1","alpha":"2","3":"first"}"#) + "," + approval("r2", tool: "mcp__x__y", input: #"{"b":1,"a":{"d":1,"c":2}}"#))
        let decoded = try SSEEvent(name: "status", data: text).decode(ChatStatus.self)
        XCTAssertEqual(decoded.pending.map(\.requestID), ["r1", "r2"])
        XCTAssertEqual(Approvals.parts(of: decoded.pending[0]).fields.map(\.label), ["3", "zeta", "alpha"])
        XCTAssertEqual(Approvals.parts(of: decoded.pending[1]).fields, [.init(label: "b", value: "1"), .init(label: "a", value: "{\n  \"d\": 1,\n  \"c\": 2\n}")])
        XCTAssertEqual(Approvals.allInput(of: decoded.pending[0]), "{\n  \"3\": \"first\",\n  \"zeta\": \"1\",\n  \"alpha\": \"2\"\n}")
    }

    func testAChromeCardShowsANestedValueInWrittenOrderOnOneLine() throws {
        let event = SSEEvent(name: "approval", data: approval("r", tool: chrome, input: #"{"opts":{"y":1,"x":[{"b":1,"a":2}]}}"#))
        let decoded = try event.decode(PendingApproval.self)
        XCTAssertEqual(Approvals.parts(of: decoded).fields, [.init(label: "opts", value: #"{"y":1,"x":[{"b":1,"a":2}]}"#)])
    }

    func testAnInputDecodedWithNoRawBytesFallsBackToSortedKeys() throws {
        let decoded = try JSONDecoder().decode(PendingApproval.self, from: Data(approval("r", tool: chrome, input: #"{"zeta":1,"alpha":2}"#).utf8))
        XCTAssertEqual(Approvals.parts(of: decoded).fields.map(\.label), ["alpha", "zeta"])
    }

    func testTheClientsDecodeKeepsTheOrderToo() async throws {
        let address = try XCTUnwrap(ServerAddress("https://ghost.example.com"))
        let client = GhostShellClient(address: address, store: MemoryTokenStore())
        let decoded: ChatStatus = try client.decode(Data(status(approval("r", tool: chrome, input: #"{"zeta":1,"alpha":2}"#)).utf8))
        XCTAssertEqual(Approvals.parts(of: decoded.pending[0]).fields.map(\.label), ["zeta", "alpha"])
    }

    func testObjectsWithTheSameMembersAreEqualInAnyOrder() {
        XCTAssertEqual(JSONValue.object(["a": .null, "b": .null]), .object(["b": .null, "a": .null]))
    }
}
