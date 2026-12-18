import Foundation

extension CodingUserInfoKey {
    /// The raw bytes a decode is reading, as `RawJSON`, for a type that needs what `Decoder` drops, such as the order of an object's keys.
    static let rawJSON = CodingUserInfoKey(rawValue: "ghostshell.rawJSON")!
}

/// The bytes of one JSON document, read in order on first use. `JSONDecoder` hands a keyed container its keys in no order, so a type that shows an object's fields as the page does
/// finds its own place here by its coding path.
final class RawJSON: @unchecked Sendable {
    private let data: Data
    private lazy var root: JSONValue? = JSONOrder.parse(data)

    init(_ data: Data) { self.data = data }

    /// The value at `path`, with every object in it in the order it was written. Nil when the path does not lead to one.
    func value(at path: [CodingKey]) -> JSONValue? {
        var node = root
        for step in path {
            if let index = step.intValue, case .array(let items)? = node, items.indices.contains(index) { node = items[index] }
            else if case .object(let o)? = node, let next = o[step.stringValue] { node = next }
            else { return nil }
        }
        return node
    }
}

/// A JSON reader that keeps key order, run on text `JSONDecoder` has already accepted. A repeated key keeps its first place and its last value, and an escaped key is the key it spells, as `JSON.parse` does.
enum JSONOrder {
    private static let maxDepth = 256

    static func parse(_ data: Data) -> JSONValue? {
        var reader = Reader(bytes: [UInt8](data))
        reader.skipSpace()
        guard let value = reader.value(depth: 0) else { return nil }
        reader.skipSpace()
        return reader.at == reader.bytes.count ? value : nil
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipSpace() {
            while at < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[at]) { at += 1 }
        }

        mutating func take(_ text: String) -> Bool {
            let word = Array(text.utf8)
            guard bytes.count - at >= word.count, Array(bytes[at..<at + word.count]) == word else { return false }
            at += word.count
            return true
        }

        mutating func value(depth: Int) -> JSONValue? {
            guard depth < JSONOrder.maxDepth, at < bytes.count else { return nil }
            switch bytes[at] {
            case UInt8(ascii: "{"): return object(depth: depth)
            case UInt8(ascii: "["): return array(depth: depth)
            case UInt8(ascii: "\""): return string().map(JSONValue.string)
            case UInt8(ascii: "t"): return take("true") ? .bool(true) : nil
            case UInt8(ascii: "f"): return take("false") ? .bool(false) : nil
            case UInt8(ascii: "n"): return take("null") ? .null : nil
            default: return number()
            }
        }

        mutating func object(depth: Int) -> JSONValue? {
            at += 1
            var order: [String] = []
            var values: [String: JSONValue] = [:]
            skipSpace()
            if at < bytes.count, bytes[at] == UInt8(ascii: "}") { at += 1; return .object(JSONObject(ordered: [], values: [:])) }
            while true {
                skipSpace()
                guard at < bytes.count, bytes[at] == UInt8(ascii: "\""), let key = string() else { return nil }
                skipSpace()
                guard at < bytes.count, bytes[at] == UInt8(ascii: ":") else { return nil }
                at += 1
                skipSpace()
                guard let member = value(depth: depth + 1) else { return nil }
                if values.updateValue(member, forKey: key) == nil { order.append(key) }
                skipSpace()
                guard at < bytes.count else { return nil }
                if bytes[at] == UInt8(ascii: ",") { at += 1; continue }
                guard bytes[at] == UInt8(ascii: "}") else { return nil }
                at += 1
                return .object(JSONObject(ordered: order, values: values))
            }
        }

        mutating func array(depth: Int) -> JSONValue? {
            at += 1
            var items: [JSONValue] = []
            skipSpace()
            if at < bytes.count, bytes[at] == UInt8(ascii: "]") { at += 1; return .array([]) }
            while true {
                skipSpace()
                guard let item = value(depth: depth + 1) else { return nil }
                items.append(item)
                skipSpace()
                guard at < bytes.count else { return nil }
                if bytes[at] == UInt8(ascii: ",") { at += 1; continue }
                guard bytes[at] == UInt8(ascii: "]") else { return nil }
                at += 1
                return .array(items)
            }
        }

        mutating func number() -> JSONValue? {
            let start = at
            while at < bytes.count, "+-.eE0123456789".utf8.contains(bytes[at]) { at += 1 }
            guard at > start, let text = String(bytes: bytes[start..<at], encoding: .utf8), let number = Double(text), number.isFinite else { return nil }
            return .number(number)
        }

        mutating func string() -> String? {
            at += 1
            var units: [UInt16] = []
            var raw: [UInt8] = []
            func flush() { if !raw.isEmpty { units.append(contentsOf: String(decoding: raw, as: UTF8.self).utf16); raw = [] } }
            while at < bytes.count {
                let byte = bytes[at]
                at += 1
                switch byte {
                case UInt8(ascii: "\""):
                    flush()
                    return String(decoding: units, as: UTF16.self)
                case UInt8(ascii: "\\"):
                    flush()
                    guard at < bytes.count else { return nil }
                    let escape = bytes[at]
                    at += 1
                    switch escape {
                    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): units.append(UInt16(escape))
                    case UInt8(ascii: "b"): units.append(0x08)
                    case UInt8(ascii: "f"): units.append(0x0C)
                    case UInt8(ascii: "n"): units.append(0x0A)
                    case UInt8(ascii: "r"): units.append(0x0D)
                    case UInt8(ascii: "t"): units.append(0x09)
                    case UInt8(ascii: "u"):
                        guard at + 4 <= bytes.count, let hex = String(bytes: bytes[at..<at + 4], encoding: .utf8), hex.utf8.allSatisfy(\.isHexDigit), let unit = UInt16(hex, radix: 16) else { return nil }
                        at += 4
                        units.append(unit)
                    default: return nil
                    }
                case 0..<0x20: return nil
                default: raw.append(byte)
                }
            }
            return nil
        }
    }
}

private extension UInt8 {
    var isHexDigit: Bool { (0x30...0x39).contains(self) || (0x41...0x46).contains(self) || (0x61...0x66).contains(self) }
}
