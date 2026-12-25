// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// An extra field's type (`ExtraFieldType`). Open, so a value a newer Spoolman adds still decodes.
public struct ExtraFieldType: RawRepresentable, Codable, Hashable, Sendable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let text = ExtraFieldType(rawValue: "text")
    public static let integer = ExtraFieldType(rawValue: "integer")
    public static let integerRange = ExtraFieldType(rawValue: "integer_range")
    public static let float = ExtraFieldType(rawValue: "float")
    public static let floatRange = ExtraFieldType(rawValue: "float_range")
    public static let datetime = ExtraFieldType(rawValue: "datetime")
    public static let boolean = ExtraFieldType(rawValue: "boolean")
    public static let choice = ExtraFieldType(rawValue: "choice")

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// `GET /api/v1/field/{entity_type}`: a user-defined field on spools, filaments, or vendors.
public struct ExtraField: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var name: String
    public var order: Int
    public var unit: String?
    public var fieldType: ExtraFieldType
    /// JSON-encoded, like the values.
    public var defaultValue: String?
    public var choices: [String]?
    public var multiChoice: Bool?
    public var entityType: String

    public var id: String { "\(entityType).\(key)" }

    public init(key: String, name: String, order: Int = 0, unit: String? = nil,
                fieldType: ExtraFieldType, defaultValue: String? = nil, choices: [String]? = nil,
                multiChoice: Bool? = nil, entityType: String = "spool") {
        self.key = key
        self.name = name
        self.order = order
        self.unit = unit
        self.fieldType = fieldType
        self.defaultValue = defaultValue
        self.choices = choices
        self.multiChoice = multiChoice
        self.entityType = entityType
    }

    enum CodingKeys: String, CodingKey {
        case key, name, order, unit, choices
        case fieldType = "field_type"
        case defaultValue = "default_value"
        case multiChoice = "multi_choice"
        case entityType = "entity_type"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? key
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        unit = try c.decodeIfPresent(String.self, forKey: .unit)
        fieldType = try c.decodeIfPresent(ExtraFieldType.self, forKey: .fieldType) ?? .text
        defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue)
        choices = try c.decodeIfPresent([String].self, forKey: .choices)
        multiChoice = try c.decodeIfPresent(Bool.self, forKey: .multiChoice)
        entityType = try c.decodeIfPresent(String.self, forKey: .entityType) ?? "spool"
    }
}

/// Reading extra field values, which Spoolman stores as JSON-encoded strings.
public enum ExtraValue {
    /// Decodes one stored value. A value that is not valid JSON is shown as its raw text.
    public static func decode(_ raw: String) -> JSONValue {
        guard let data = raw.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return .string(raw)
        }
        return value
    }

    /// Human text for a stored value, using the field's type when known:
    /// `"0.4 hardened"`, `"Yes"`, `"200 – 220 °C"`, `"PLA, PETG"`.
    public static func display(_ raw: String, field: ExtraField? = nil) -> String {
        let value = decode(raw)
        let unit = field?.unit.map { " \($0)" } ?? ""
        switch value {
        case .null:
            return "—"
        case .bool(let flag):
            return flag ? "Yes" : "No"
        case .number:
            return value.description + unit
        case .string(let text):
            if field?.fieldType == .datetime, let date = SpoolmanDate.parse(text) {
                return date.formatted(date: .abbreviated, time: .shortened)
            }
            return text
        case .array(let items):
            if field?.fieldType == .integerRange || field?.fieldType == .floatRange, items.count == 2 {
                return "\(items[0].description) – \(items[1].description)\(unit)"
            }
            return items.map(\.description).joined(separator: ", ")
        case .object:
            return value.description
        }
    }
}
