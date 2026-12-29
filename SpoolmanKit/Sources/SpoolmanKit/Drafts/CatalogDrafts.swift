// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Changed fields only. Extra fields and external IDs are never included, so Spoolman keeps them.
public struct CatalogPatch: Encodable, Sendable, Equatable {
    enum Value: Sendable, Equatable {
        case string(String)
        case integer(Int)
        case number(Double)
        case null
    }

    var values: [String: Value] = [:]

    public init() {}

    public var isEmpty: Bool { values.isEmpty }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        for name in values.keys.sorted() {
            let key = Key(stringValue: name)
            guard let value = values[name] else { continue }
            switch value {
            case .string(let v): try c.encode(v, forKey: key)
            case .integer(let v): try c.encode(v, forKey: key)
            case .number(let v): try c.encode(v, forKey: key)
            case .null: try c.encodeNil(forKey: key)
            }
        }
    }

    mutating func set(_ key: String, _ value: String?) {
        values[key] = value.map { Value.string($0) } ?? .null
    }

    mutating func set(_ key: String, number: Double?) {
        values[key] = number.map { Value.number($0) } ?? .null
    }

    mutating func set(_ key: String, integer: Int?) {
        values[key] = integer.map { Value.integer($0) } ?? .null
    }
}

enum CatalogInput {
    enum Rule {
        case nonnegative, positive
    }

    /// Full precision, so an edit form doesn't round what is saved.
    static func text(_ value: Double?) -> String {
        guard let value else { return "" }
        if value == value.rounded(), abs(value) < 1_000_000_000_000_000 {
            return String(Int64(value))
        }
        return String(value)
    }

    static func number(_ text: String, _ label: String, rule: Rule = .nonnegative,
                       problems: inout [String]) -> Double? {
        guard let clean = FormNumber.text(text) else { return nil }
        guard let value = SpoolmanFormat.parseNumber(clean) else {
            problems.append("\(label) is not a number.")
            return nil
        }
        if value < 0 {
            problems.append("\(label) can't be below 0.")
            return nil
        }
        if rule == .positive && value == 0 {
            problems.append("\(label) must be above 0.")
            return nil
        }
        return value
    }

    static func integer(_ text: String, _ label: String, problems: inout [String]) -> Int? {
        guard let value = number(text, label, problems: &problems) else { return nil }
        guard value == value.rounded() else {
            problems.append("\(label) must be a whole number.")
            return nil
        }
        guard value < 2_147_483_647 else {
            problems.append("\(label) is too large.")
            return nil
        }
        return Int(value)
    }

    static func length(_ text: String, _ label: String, max: Int, problems: inout [String]) {
        // Spoolman counts Unicode code points.
        if let clean = FormNumber.text(text), clean.unicodeScalars.count > max {
            problems.append("\(label) can be at most \(max) characters.")
        }
    }

    static func color(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = Set("0123456789abcdefABCDEF#")
        guard clean.allSatisfy({ allowed.contains($0) }) else { return nil }
        return HexColor.normalize(clean)
    }
}

public enum CatalogColorMode: String, CaseIterable, Identifiable, Sendable {
    case single, multiple

    public var id: String { rawValue }
    public var title: String { self == .single ? "Single colour" : "Multiple colours" }
}

/// Create or edit a filament. A nil original means a new filament.
public struct CatalogFilamentDraft: Equatable, Sendable {
    public private(set) var original: Filament?
    public var name = ""
    public var vendorID: Int?
    /// A new vendor to create before a new filament. Used only when creating.
    public var createsVendor = false
    public var newVendorName = ""
    /// A vendor this draft already created, kept if creating the filament then fails.
    public private(set) var createdVendor: Vendor?
    public var material = ""
    public var density = ""
    public var diameter = "1.75"
    public var weight = "1000"
    public var spoolWeight = ""
    public var articleNumber = ""
    public var comment = ""
    public var extruderTemp = ""
    public var bedTemp = ""
    public var price = ""
    public var colorMode: CatalogColorMode = .single
    public var colorHex = ""
    public var multiColorHexes = ""
    public var multiColorDirection: MultiColorDirection = .coaxial

    public init(vendorID: Int? = nil) {
        self.vendorID = vendorID
    }

    public init(_ filament: Filament) {
        original = filament
        name = filament.name ?? ""
        vendorID = filament.vendor?.id
        material = filament.material ?? ""
        density = CatalogInput.text(filament.density)
        diameter = CatalogInput.text(filament.diameter)
        weight = CatalogInput.text(filament.weight)
        spoolWeight = CatalogInput.text(filament.spoolWeight)
        articleNumber = filament.articleNumber ?? ""
        comment = filament.comment ?? ""
        extruderTemp = filament.settingsExtruderTemp.map { String($0) } ?? ""
        bedTemp = filament.settingsBedTemp.map { String($0) } ?? ""
        price = CatalogInput.text(filament.price)
        colorHex = filament.colorHex ?? ""
        multiColorHexes = filament.multiColorHexes ?? ""
        if let multi = filament.multiColorHexes, !multi.isEmpty {
            colorMode = .multiple
        }
        multiColorDirection = filament.multiColorDirection ?? .coaxial
    }

    public var isEditing: Bool { original != nil }

    public var hasChanges: Bool { original.map { self != CatalogFilamentDraft($0) } ?? true }

    public var directionChoices: [MultiColorDirection] {
        var choices: [MultiColorDirection] = [.coaxial, .longitudinal]
        if !choices.contains(multiColorDirection) { choices.append(multiColorDirection) }
        return choices
    }

    public static func directionTitle(_ direction: MultiColorDirection) -> String {
        switch direction {
        case .coaxial: return "Side by side"
        case .longitudinal: return "Along the length"
        default: return direction.rawValue
        }
    }

    /// Fills in typical values for a new filament's material.
    public mutating func applyMaterialDefaults(previous: String) {
        guard !isEditing else { return }
        var existing = FilamentDraft()
        existing.material = material
        existing.density = density
        existing.extruderTemp = extruderTemp
        existing.bedTemp = bedTemp
        existing.applyMaterialDefaults(previous: previous)
        density = existing.density
        extruderTemp = existing.extruderTemp
        bedTemp = existing.bedTemp
    }

    public var problems: [String] {
        var problems: [String] = []
        _ = build(&problems)
        if !isEditing && createsVendor {
            if FormNumber.text(newVendorName) == nil {
                problems.append("Enter the new vendor's name.")
            }
            CatalogInput.length(newVendorName, "Vendor name", max: 64, problems: &problems)
        }
        return problems
    }

    private func normalizedMulti() -> String? {
        let parts = multiColorHexes.split(separator: ",", omittingEmptySubsequences: false)
        return parts.map { CatalogInput.color(String($0)) ?? String($0) }.joined(separator: ",")
    }

    /// Builds a PATCH for an existing filament, or every field for a new one.
    private func build(_ problems: inout [String]) -> CatalogPatch {
        var patch = CatalogPatch()
        let old = original
        let initial = old.map { CatalogFilamentDraft($0) }

        func changed(_ path: KeyPath<CatalogFilamentDraft, String>) -> Bool {
            guard let initial else { return true }
            return self[keyPath: path] != initial[keyPath: path]
        }

        let identityChanged = initial == nil || name != initial?.name || material != initial?.material
        if identityChanged && FormNumber.text(name) == nil && FormNumber.text(material) == nil {
            problems.append("Enter a filament name or material.")
        }

        let texts: [(KeyPath<CatalogFilamentDraft, String>, String, String, Int)] = [
            (\.name, "name", "Name", 64),
            (\.material, "material", "Material", 64),
            (\.articleNumber, "article_number", "Article number", 64),
            (\.comment, "comment", "Comment", 1024),
        ]
        for (path, key, label, max) in texts where changed(path) {
            let text = self[keyPath: path]
            CatalogInput.length(text, label, max: max, problems: &problems)
            let value = FormNumber.text(text)
            if old != nil || value != nil { patch.set(key, value) }
        }

        if let old {
            if vendorID != old.vendor?.id { patch.set("vendor_id", integer: vendorID) }
        } else if let vendorID, !createsVendor {
            patch.set("vendor_id", integer: vendorID)
        }

        let numbers: [(KeyPath<CatalogFilamentDraft, String>, String, String, CatalogInput.Rule)] = [
            (\.density, "density", "Density", .positive),
            (\.diameter, "diameter", "Diameter", .positive),
            (\.weight, "weight", "Filament weight", .positive),
            (\.spoolWeight, "spool_weight", "Empty spool weight", .nonnegative),
            (\.price, "price", "Price", .nonnegative),
        ]
        for (path, key, label, rule) in numbers where changed(path) {
            let text = self[keyPath: path]
            var value = CatalogInput.number(text, label, rule: rule, problems: &problems)
            if FormNumber.text(text) == nil && (key == "density" || key == "diameter") {
                if key == "density" && old == nil {
                    value = MaterialDefaults.values(for: material)?.density ?? MaterialDefaults.fallbackDensity
                } else {
                    problems.append("Enter the \(label.lowercased()).")
                    continue
                }
            }
            if value == nil && FormNumber.text(text) != nil { continue }
            if old != nil || value != nil { patch.set(key, number: value) }
        }

        let temperatures: [(KeyPath<CatalogFilamentDraft, String>, String, String)] = [
            (\.extruderTemp, "settings_extruder_temp", "Nozzle temperature"),
            (\.bedTemp, "settings_bed_temp", "Bed temperature"),
        ]
        for (path, key, label) in temperatures where changed(path) {
            let text = self[keyPath: path]
            let value = CatalogInput.integer(text, label, problems: &problems)
            if value == nil && FormNumber.text(text) != nil { continue }
            if old != nil || value != nil { patch.set(key, integer: value) }
        }

        // Spoolman validates the colour fields together: when one changes, send all three.
        var colorsChanged = initial == nil
        if let initial {
            colorsChanged = colorMode != initial.colorMode
            if colorMode == .single {
                colorsChanged = colorsChanged || colorHex != initial.colorHex
            } else {
                colorsChanged = colorsChanged || multiColorHexes != initial.multiColorHexes
                    || multiColorDirection != initial.multiColorDirection
            }
        }
        if colorsChanged {
            var single: String?
            var multi: String?
            switch colorMode {
            case .single:
                if let text = FormNumber.text(colorHex) {
                    single = CatalogInput.color(text)
                    if single == nil {
                        problems.append("Colour must be a hex code like FF8800.")
                    }
                }
            case .multiple:
                let parts = multiColorHexes.split(separator: ",", omittingEmptySubsequences: false)
                var valid = parts.count >= 2
                for part in parts where CatalogInput.color(String(part)) == nil { valid = false }
                let joined = normalizedMulti() ?? ""
                if !valid {
                    problems.append("Enter at least two hex colours separated by commas, like FF0000,00FF00.")
                } else if joined.count > 128 {
                    problems.append("The colour list is too long.")
                }
                multi = joined
            }
            if old != nil || single != nil || multi != nil {
                if old != nil {
                    patch.set("color_hex", single)
                    patch.set("multi_color_hexes", multi)
                    patch.set("multi_color_direction", multi == nil ? nil : multiColorDirection.rawValue)
                } else if single != nil {
                    patch.set("color_hex", single)
                } else if multi != nil {
                    patch.set("multi_color_hexes", multi)
                    patch.set("multi_color_direction", multiColorDirection.rawValue)
                }
            }
        }
        return patch
    }

    public func patch() throws -> CatalogPatch {
        var problems: [String] = []
        let result = build(&problems)
        if let first = problems.first { throw DraftError.invalid(first) }
        return result
    }

    mutating func rememberCreatedVendor(_ vendor: Vendor) {
        createdVendor = vendor
        vendorID = vendor.id
        createsVendor = false
        newVendorName = ""
    }

    func createBody() throws -> CatalogPatch {
        if let first = problems.first { throw DraftError.invalid(first) }
        var ignored: [String] = []
        return build(&ignored)
    }

    /// Converts the validated values to the existing create request.
    public func request() throws -> FilamentCreate {
        let body = try createBody()
        func string(_ key: String) -> String? {
            if case .string(let value)? = body.values[key] { return value }
            return nil
        }
        func number(_ key: String) -> Double? {
            if case .number(let value)? = body.values[key] { return value }
            return nil
        }
        func integer(_ key: String) -> Int? {
            if case .integer(let value)? = body.values[key] { return value }
            return nil
        }
        let direction = string("multi_color_direction").map { MultiColorDirection(rawValue: $0) }
        return FilamentCreate(
            name: string("name"), vendorID: integer("vendor_id"), material: string("material"),
            price: number("price"), density: number("density") ?? MaterialDefaults.fallbackDensity,
            diameter: number("diameter") ?? 1.75, weight: number("weight"),
            spoolWeight: number("spool_weight"), articleNumber: string("article_number"),
            comment: string("comment"), settingsExtruderTemp: integer("settings_extruder_temp"),
            settingsBedTemp: integer("settings_bed_temp"), colorHex: string("color_hex"),
            multiColorHexes: string("multi_color_hexes"), multiColorDirection: direction)
    }
}

/// Create or edit a vendor. A nil original means a new vendor.
public struct CatalogVendorDraft: Equatable, Sendable {
    public let original: Vendor?
    public var name = ""
    public var comment = ""
    public var emptySpoolWeight = ""

    public init() {
        original = nil
    }

    public init(_ vendor: Vendor) {
        original = vendor
        name = vendor.name
        comment = vendor.comment ?? ""
        emptySpoolWeight = CatalogInput.text(vendor.emptySpoolWeight)
    }

    public var isEditing: Bool { original != nil }
    public var hasChanges: Bool { original.map { self != CatalogVendorDraft($0) } ?? true }

    public var problems: [String] {
        var problems: [String] = []
        _ = build(&problems)
        return problems
    }

    public func patch() throws -> CatalogPatch {
        var problems: [String] = []
        let result = build(&problems)
        if let first = problems.first { throw DraftError.invalid(first) }
        return result
    }

    public func request() throws -> VendorCreate {
        var problems: [String] = []
        let weight = CatalogInput.number(emptySpoolWeight, "Empty spool weight", problems: &problems)
        _ = build(&problems)
        if let first = problems.first { throw DraftError.invalid(first) }
        return VendorCreate(name: FormNumber.text(name) ?? "", comment: FormNumber.text(comment),
                            emptySpoolWeight: weight)
    }

    private func build(_ problems: inout [String]) -> CatalogPatch {
        var patch = CatalogPatch()
        let initial = original.map { CatalogVendorDraft($0) }
        if initial == nil || name != initial?.name {
            if FormNumber.text(name) == nil {
                problems.append("Enter the vendor's name.")
            }
            CatalogInput.length(name, "Name", max: 64, problems: &problems)
            patch.set("name", FormNumber.text(name))
        }
        if initial == nil || comment != initial?.comment {
            CatalogInput.length(comment, "Comment", max: 1024, problems: &problems)
            let value = FormNumber.text(comment)
            if original != nil || value != nil { patch.set("comment", value) }
        }
        if initial == nil || emptySpoolWeight != initial?.emptySpoolWeight {
            let value = CatalogInput.number(emptySpoolWeight, "Empty spool weight", problems: &problems)
            if value != nil || FormNumber.text(emptySpoolWeight) == nil {
                if original != nil || value != nil { patch.set("empty_spool_weight", number: value) }
            }
        }
        return patch
    }
}
