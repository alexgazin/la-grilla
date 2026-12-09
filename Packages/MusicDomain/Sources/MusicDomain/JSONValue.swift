import Foundation

/// 57 · A JSON value that is Sendable, so schemas and request parts can be static constants
/// (a `[String: Any]` can't). Encoded with sorted keys for stable, cache-friendly requests.
public indirect enum JSONValue: Sendable, Equatable, Encodable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// The value as Foundation objects (for JSONSerialization-based bodies).
    public var foundation: Any {
        switch self {
        case .string(let value): value
        case .int(let value): value
        case .double(let value): value
        case .bool(let value): value
        case .array(let value): value.map(\.foundation)
        case .object(let value): value.mapValues(\.foundation)
        case .null: NSNull()
        }
    }
}

/// Builders for structured-output schemas: every property is required and every object closes
/// with `additionalProperties: false` (numeric and length bounds are enforced in code instead).
public enum Schema {
    public static func object(_ properties: [String: JSONValue], description: String? = nil) -> JSONValue {
        var value: [String: JSONValue] = ["type": .string("object"), "properties": .object(properties),
                                          "required": .array(properties.keys.sorted().map(JSONValue.string)), "additionalProperties": .bool(false)]
        if let description { value["description"] = .string(description) }
        return .object(value)
    }
    public static func array(_ items: JSONValue, description: String? = nil) -> JSONValue {
        var value: [String: JSONValue] = ["type": .string("array"), "items": items]
        if let description { value["description"] = .string(description) }
        return .object(value)
    }
    public static func string(_ description: String? = nil) -> JSONValue {
        description.map { .object(["type": .string("string"), "description": .string($0)]) } ?? .object(["type": .string("string")])
    }
    public static func int(_ description: String? = nil) -> JSONValue {
        description.map { .object(["type": .string("integer"), "description": .string($0)]) } ?? .object(["type": .string("integer")])
    }
    public static func number(_ description: String? = nil) -> JSONValue {
        description.map { .object(["type": .string("number"), "description": .string($0)]) } ?? .object(["type": .string("number")])
    }
    public static func bool(_ description: String? = nil) -> JSONValue {
        description.map { .object(["type": .string("boolean"), "description": .string($0)]) } ?? .object(["type": .string("boolean")])
    }
    public static func oneOf(_ values: [String], description: String? = nil) -> JSONValue {
        var value: [String: JSONValue] = ["type": .string("string"), "enum": .array(values.map(JSONValue.string))]
        if let description { value["description"] = .string(description) }
        return .object(value)
    }
}
