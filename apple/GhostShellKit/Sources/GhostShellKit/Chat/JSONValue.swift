import Foundation

/// Any JSON, for the parts of a chat the app shows without knowing their shape, such as a tool's input.
public enum JSONValue: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(JSONObject(try c.decode([String: JSONValue].self))) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v.values)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o.values[key] }
        return nil
    }

    public var string: String? { if case .string(let s) = self { s } else { nil } }
    public var array: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    public var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    public var number: Double? { if case .number(let n) = self { n } else { nil } }

    /// Two-space indented JSON, as `JSON.stringify(value, null, 2)` writes it. Keys follow the object's order.
    public func pretty() -> String {
        var out = ""
        write(&out, depth: 0, indented: true)
        return out
    }

    /// One line, as `JSON.stringify(value)` writes it.
    public func compact() -> String {
        var out = ""
        write(&out, depth: 0, indented: false)
        return out
    }

    private func write(_ out: inout String, depth: Int, indented: Bool) {
        let pad = indented ? String(repeating: "  ", count: depth + 1) : ""
        let close = indented ? String(repeating: "  ", count: depth) : ""
        let newline = indented ? "\n" : ""
        switch self {
        case .null: out += "null"
        case .bool(let v): out += v ? "true" : "false"
        case .number(let v): out += v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
        case .string(let v): out += Self.quote(v)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "[" + newline
            for (n, item) in items.enumerated() {
                out += pad
                item.write(&out, depth: depth + 1, indented: indented)
                out += n < items.count - 1 ? "," + newline : newline
            }
            out += close + "]"
        case .object(let fields):
            if fields.isEmpty { out += "{}"; return }
            out += "{" + newline
            for (n, key) in fields.keys.enumerated() {
                out += pad + Self.quote(key) + (indented ? ": " : ":")
                fields.values[key]?.write(&out, depth: depth + 1, indented: indented)
                out += n < fields.keys.count - 1 ? "," + newline : newline
            }
            out += close + "}"
        }
    }

    private static func quote(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(text) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }
}
