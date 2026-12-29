// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

extension ExtraFieldType {
    /// The types this app can edit. A type a newer Spoolman adds is shown but not edited.
    public static let known: [ExtraFieldType] = [
        .text, .integer, .integerRange, .float, .floatRange, .datetime, .boolean, .choice,
    ]

    public var isKnown: Bool { Self.known.contains(self) }
}

extension ExtraField {
    /// A choice field that takes several choices.
    public var isMultiChoice: Bool { fieldType == .choice && multiChoice == true }

    /// Fields in display order: by `order`, ties keeping the server's order.
    public static func sorted(_ fields: [ExtraField]) -> [ExtraField] {
        fields.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }
}

extension ExtraValue {
    /// The stored form of a JSON value: the JSON text, e.g. `"\\"hello\\""`, `42`, `[1,2]`, `true`.
    public static func encode(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A JSON number as text, without a trailing `.0` for whole numbers.
    static func numberText(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }
}

/// One extra field's value in a PATCH `extra` map: the JSON-encoded string to store, or
/// `null` to clear it (Spoolman then stores no value for that field).
public enum ExtraChange: Codable, Sendable, Equatable, ExpressibleByStringLiteral,
                         ExpressibleByNilLiteral {
    case set(String)
    case clear

    public init(stringLiteral value: String) { self = .set(value) }
    public init(nilLiteral: ()) { self = .clear }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .clear } else { self = .set(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .set(let value): try c.encode(value)
        case .clear: try c.encodeNil()
        }
    }
}

/// What the user entered for one extra field, as form state. Text, numbers and range ends are
/// kept as typed text; the other types use their own property.
public struct ExtraFieldInput: Equatable, Sendable {
    /// Text, integer, float, single choice (empty: none), or the raw text of an unknown type.
    public var text = ""
    /// Range start and end (either may be blank, which is stored as `null`).
    public var low = ""
    public var high = ""
    /// Boolean: nil when not set.
    public var flag: Bool?
    /// Datetime: nil when not set.
    public var date: Date?
    /// Multi-choice selection.
    public var selection: Set<String> = []

    public init() {}
}

/// The extra fields of one spool, filament, or vendor in a form: the definitions in display
/// order, what the user entered, and the values the entity had when the form opened.
public struct ExtraFieldsDraft: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// A new entity: fields start at their default, and only filled-in fields are sent.
        case create
        /// An existing entity: only changed fields are sent, and an emptied field is cleared.
        case edit
    }

    public private(set) var fields: [ExtraField]
    public var inputs: [String: ExtraFieldInput]
    /// Stored values when the form opened (JSON-encoded strings, keyed by field key).
    public private(set) var original: [String: String]
    public let mode: Mode

    /// - Parameters:
    ///   - fields: the entity type's definitions (`GET /field/{entity}`), in any order.
    ///   - values: the entity's stored extra values; empty for a new entity.
    public init(fields: [ExtraField], values: [String: String] = [:], mode: Mode) {
        let sorted = ExtraField.sorted(fields)
        self.fields = sorted
        self.original = values
        self.mode = mode
        var inputs: [String: ExtraFieldInput] = [:]
        for field in sorted {
            let raw = mode == .create ? field.defaultValue : values[field.key]
            inputs[field.key] = Self.input(for: raw, field: field)
        }
        self.inputs = inputs
    }

    /// Replaces the definitions (for example when they finish loading) and keeps what the
    /// user already entered for fields that are still defined.
    public mutating func update(fields newFields: [ExtraField]) {
        let fresh = ExtraFieldsDraft(fields: newFields, values: original, mode: mode)
        var merged = fresh
        for field in fresh.fields where fields.contains(where: { $0.key == field.key }) {
            if let input = inputs[field.key] { merged.inputs[field.key] = input }
        }
        self = merged
    }

    public subscript(key: String) -> ExtraFieldInput {
        get { inputs[key] ?? ExtraFieldInput() }
        set { inputs[key] = newValue }
    }

    /// Form state showing a stored (or default) value.
    static func input(for raw: String?, field: ExtraField) -> ExtraFieldInput {
        var input = ExtraFieldInput()
        guard let raw else { return input }
        let value = ExtraValue.decode(raw)
        if case .null = value { return input }
        switch field.fieldType {
        case .text:
            if case .string(let text) = value { input.text = text } else { input.text = value.description }
        case .integer, .float:
            if case .number(let number) = value {
                input.text = ExtraValue.numberText(number)
            } else {
                input.text = value.description
            }
        case .integerRange, .floatRange:
            if case .array(let items) = value, items.count == 2 {
                if case .number(let low) = items[0] { input.low = ExtraValue.numberText(low) }
                if case .number(let high) = items[1] { input.high = ExtraValue.numberText(high) }
            }
        case .datetime:
            if case .string(let text) = value { input.date = SpoolmanDate.parse(text) }
        case .boolean:
            if case .bool(let flag) = value { input.flag = flag }
        case .choice:
            if field.isMultiChoice {
                if case .array(let items) = value {
                    input.selection = Set(items.compactMap { if case .string(let s) = $0 { return s }; return nil })
                }
            } else if case .string(let text) = value {
                input.text = text
            }
        default:
            input.text = raw
        }
        return input
    }

    /// The value the form would store for a field: a JSON-encoded string, or nil when empty.
    /// Throws `DraftError` when the entry is not valid for the field's type.
    func encoded(_ field: ExtraField) throws -> String? {
        let input = self[field.key]
        let name = field.name
        switch field.fieldType {
        case .text:
            return input.text.isEmpty ? nil : ExtraValue.encode(.string(input.text))
        case .integer:
            guard let text = FormNumber.text(input.text) else { return nil }
            guard let number = Self.parseInteger(text) else {
                throw DraftError.invalid("\(name) must be a whole number.")
            }
            return String(number)
        case .float:
            guard let text = FormNumber.text(input.text) else { return nil }
            guard let number = Self.parseDecimal(text) else {
                throw DraftError.invalid("\(name) must be a number.")
            }
            return ExtraValue.numberText(number)
        case .integerRange, .floatRange:
            let integer = field.fieldType == .integerRange
            let low = try Self.rangeEnd(input.low, name: name, integer: integer)
            let high = try Self.rangeEnd(input.high, name: name, integer: integer)
            if low == nil, high == nil { return nil }
            if let low, let high, low > high {
                throw DraftError.invalid("\(name): the start is above the end.")
            }
            let lowText = low.map { integer ? String(Int64($0)) : ExtraValue.numberText($0) } ?? "null"
            let highText = high.map { integer ? String(Int64($0)) : ExtraValue.numberText($0) } ?? "null"
            return "[\(lowText),\(highText)]"
        case .datetime:
            return input.date.map { ExtraValue.encode(.string(SpoolmanDate.format($0))) }
        case .boolean:
            return input.flag.map { $0 ? "true" : "false" }
        case .choice:
            let choices = field.choices ?? []
            if field.isMultiChoice {
                if input.selection.isEmpty { return nil }
                // Keep the definition's order, then any stored choice it no longer lists.
                let ordered = choices.filter { input.selection.contains($0) }
                    + input.selection.filter { !choices.contains($0) }.sorted()
                return ExtraValue.encode(.array(ordered.map { .string($0) }))
            }
            if input.text.isEmpty { return nil }
            if !choices.isEmpty, !choices.contains(input.text) {
                // A stored choice that was removed from the definition may stay as it is.
                let stored = original[field.key].map(ExtraValue.decode)
                if mode == .edit, stored == .string(input.text) {
                    return ExtraValue.encode(.string(input.text))
                }
                throw DraftError.invalid("\(name): \"\(input.text)\" is not one of the choices.")
            }
            return ExtraValue.encode(.string(input.text))
        default:
            return nil
        }
    }

    static func parseInteger(_ text: String) -> Int64? {
        var body = Substring(text)
        if body.hasPrefix("+") { body = body.dropFirst() }
        let digits = body.hasPrefix("-") ? body.dropFirst() : body
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(body)
    }

    /// A decimal number with a dot or a comma, no units.
    static func parseDecimal(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        if cleaned.contains(","), !cleaned.contains(".") {
            cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    static func rangeEnd(_ text: String, name: String, integer: Bool) throws -> Double? {
        guard let trimmed = FormNumber.text(text) else { return nil }
        if integer {
            guard let value = parseInteger(trimmed) else {
                throw DraftError.invalid("\(name) must be whole numbers.")
            }
            return Double(value)
        }
        guard let value = parseDecimal(trimmed) else {
            throw DraftError.invalid("\(name) must be numbers.")
        }
        return value
    }

    /// What is wrong with the entries, in field order.
    public var problems: [String] {
        fields.compactMap { field in
            do { _ = try encoded(field); return nil } catch { return error.localizedDescription }
        }
    }

    /// The `extra` map for creating the entity: every filled-in field. Nil when there is none.
    public func createValues() throws -> [String: String]? {
        var result: [String: String] = [:]
        for field in fields where field.fieldType.isKnown {
            if let value = try encoded(field) { result[field.key] = value }
        }
        return result.isEmpty ? nil : result
    }

    /// The `extra` map for a PATCH: changed fields only, with `.clear` for an emptied field.
    /// Nil when nothing changed. Fields left out keep their stored value on the server.
    public func changes() throws -> [String: ExtraChange]? {
        var result: [String: ExtraChange] = [:]
        for field in fields where field.fieldType.isKnown {
            let new = try encoded(field)
            let old = original[field.key]
            switch (old, new) {
            case (nil, nil):
                continue
            case (_, nil):
                result[field.key] = .clear
            case let (old?, new?):
                if ExtraValue.decode(old) != ExtraValue.decode(new) { result[field.key] = .set(new) }
            case (nil, let new?):
                result[field.key] = .set(new)
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Whether an edit changed any extra field (invalid entries count as changed).
    public var hasChanges: Bool {
        guard mode == .edit else { return (try? createValues()) != nil || !problems.isEmpty }
        do { return try changes() != nil } catch { return true }
    }

    /// Stored values whose key has no definition (for example a field deleted elsewhere),
    /// sorted by key, for read-only display.
    public var undefinedValues: [(key: String, value: String)] {
        let defined = Set(fields.map(\.key))
        return original.filter { !defined.contains($0.key) }.sorted { $0.key < $1.key }
            .map { (key: $0.key, value: $0.value) }
    }
}

/// One row of extra values on a detail view.
public struct ExtraDisplayRow: Identifiable, Hashable, Sendable {
    public var key: String
    public var name: String
    public var value: String
    public var id: String { key }
}

extension ExtraValue {
    /// The extra values an entity has, for display: defined fields in their order, then any
    /// other stored keys by key.
    public static func rows(extra: [String: String], fields: [ExtraField]) -> [ExtraDisplayRow] {
        let sorted = ExtraField.sorted(fields)
        var rows = sorted.compactMap { field -> ExtraDisplayRow? in
            guard let raw = extra[field.key] else { return nil }
            return ExtraDisplayRow(key: field.key, name: field.name, value: display(raw, field: field))
        }
        let defined = Set(sorted.map(\.key))
        for key in extra.keys.filter({ !defined.contains($0) }).sorted() {
            rows.append(ExtraDisplayRow(key: key, name: key, value: display(extra[key] ?? "")))
        }
        return rows
    }
}
