import Foundation

/// A JSON object that remembers its key order, in the order a JavaScript object lists them: keys that are array indexes first, ascending, then the rest as they were written.
/// Two objects with the same members are equal whatever their order.
public struct JSONObject: Hashable, Sendable, ExpressibleByDictionaryLiteral {
    public private(set) var keys: [String]
    public private(set) var values: [String: JSONValue]

    /// An object whose written order is gone: its keys come out sorted, then moved into JavaScript's order.
    public init(_ values: [String: JSONValue]) {
        self.init(ordered: values.keys.sorted(), values: values)
    }

    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var order: [String] = []
        var values: [String: JSONValue] = [:]
        for (key, value) in elements {
            if values.updateValue(value, forKey: key) == nil { order.append(key) }
        }
        self.init(ordered: order, values: values)
    }

    /// `written` lists each key once, in the order the text first used it.
    init(ordered written: [String], values: [String: JSONValue]) {
        let indexes = written.compactMap { key in Self.arrayIndex(key).map { (key, $0) } }.sorted { $0.1 < $1.1 }.map(\.0)
        keys = indexes + written.filter { Self.arrayIndex($0) == nil }
        self.values = values
    }

    public var isEmpty: Bool { keys.isEmpty }
    public subscript(key: String) -> JSONValue? { values[key] }
    /// The members in order.
    public var members: [(key: String, value: JSONValue)] { keys.compactMap { key in values[key].map { (key, $0) } } }

    public static func == (a: JSONObject, b: JSONObject) -> Bool { a.values == b.values }
    public func hash(into hasher: inout Hasher) { hasher.combine(values) }

    /// A key JavaScript sorts as an array index: a whole number with no sign, no leading zero and under 2^32 - 1.
    static func arrayIndex(_ key: String) -> UInt32? {
        guard let first = key.utf8.first, key.utf8.count <= 10, key.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), first != 0x30 || key.utf8.count == 1 else { return nil }
        return UInt32(key).flatMap { $0 == .max ? nil : $0 }
    }
}
