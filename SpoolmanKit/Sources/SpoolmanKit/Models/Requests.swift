// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// One field of a PATCH body: left out, set, or cleared (sent as `null`).
public enum PatchField<Value: Encodable & Sendable & Equatable>: Sendable, Equatable {
    case unchanged
    case set(Value)
    case clear

    /// `.set` for a value, `.clear` for nil.
    public static func value(_ value: Value?) -> PatchField {
        value.map { .set($0) } ?? .clear
    }

    var isUnchanged: Bool { if case .unchanged = self { return true }; return false }
}

extension KeyedEncodingContainer {
    mutating func encode<V>(_ field: PatchField<V>, forKey key: Key) throws {
        switch field {
        case .unchanged: break
        case .set(let value): try encode(value, forKey: key)
        case .clear: try encodeNil(forKey: key)
        }
    }
}

/// `POST /api/v1/vendor` (`VendorParameters`).
public struct VendorCreate: Encodable, Sendable, Equatable {
    public var name: String
    public var comment: String?
    public var emptySpoolWeight: Double?
    /// Extra field values as JSON-encoded strings.
    public var extra: [String: String]?

    public init(name: String, comment: String? = nil, emptySpoolWeight: Double? = nil,
                extra: [String: String]? = nil) {
        self.name = name
        self.comment = comment
        self.emptySpoolWeight = emptySpoolWeight
        self.extra = extra
    }

    enum CodingKeys: String, CodingKey {
        case name, comment, extra
        case emptySpoolWeight = "empty_spool_weight"
    }
}

/// `POST /api/v1/filament` (`FilamentParameters`). Density and diameter are required.
public struct FilamentCreate: Encodable, Sendable, Equatable {
    /// ID in the external catalog the filament was imported from.
    public var externalID: String?
    public var name: String?
    public var vendorID: Int?
    public var material: String?
    public var price: Double?
    public var density: Double
    public var diameter: Double
    public var weight: Double?
    public var spoolWeight: Double?
    public var articleNumber: String?
    public var comment: String?
    public var settingsExtruderTemp: Int?
    public var settingsBedTemp: Int?
    public var colorHex: String?
    public var multiColorHexes: String?
    public var multiColorDirection: MultiColorDirection?
    /// Extra field values as JSON-encoded strings.
    public var extra: [String: String]?

    public init(name: String? = nil, vendorID: Int? = nil, material: String? = nil,
                price: Double? = nil, density: Double, diameter: Double, weight: Double? = nil,
                spoolWeight: Double? = nil, articleNumber: String? = nil, comment: String? = nil,
                settingsExtruderTemp: Int? = nil, settingsBedTemp: Int? = nil,
                colorHex: String? = nil, multiColorHexes: String? = nil,
                multiColorDirection: MultiColorDirection? = nil,
                extra: [String: String]? = nil) {
        self.name = name
        self.vendorID = vendorID
        self.material = material
        self.price = price
        self.density = density
        self.diameter = diameter
        self.weight = weight
        self.spoolWeight = spoolWeight
        self.articleNumber = articleNumber
        self.comment = comment
        self.settingsExtruderTemp = settingsExtruderTemp
        self.settingsBedTemp = settingsBedTemp
        self.colorHex = colorHex
        self.multiColorHexes = multiColorHexes
        self.multiColorDirection = multiColorDirection
        self.extra = extra
    }

    enum CodingKeys: String, CodingKey {
        case name, material, price, density, diameter, weight, comment, extra
        case vendorID = "vendor_id"
        case spoolWeight = "spool_weight"
        case articleNumber = "article_number"
        case settingsExtruderTemp = "settings_extruder_temp"
        case settingsBedTemp = "settings_bed_temp"
        case colorHex = "color_hex"
        case multiColorHexes = "multi_color_hexes"
        case multiColorDirection = "multi_color_direction"
        case externalID = "external_id"
    }
}

/// `POST /api/v1/spool` (`SpoolParameters`). Only `filament_id` is required.
///
/// Send at most one of `remainingWeight` and `usedWeight`; Spoolman refuses both.
public struct SpoolCreate: Encodable, Sendable, Equatable {
    public var filamentID: Int
    public var price: Double?
    public var initialWeight: Double?
    public var spoolWeight: Double?
    public var remainingWeight: Double?
    public var usedWeight: Double?
    public var location: String?
    public var lotNumber: String?
    public var comment: String?
    public var archived: Bool
    public var extra: [String: String]?

    public init(filamentID: Int, price: Double? = nil, initialWeight: Double? = nil,
                spoolWeight: Double? = nil, remainingWeight: Double? = nil, usedWeight: Double? = nil,
                location: String? = nil, lotNumber: String? = nil, comment: String? = nil,
                archived: Bool = false, extra: [String: String]? = nil) {
        self.filamentID = filamentID
        self.price = price
        self.initialWeight = initialWeight
        self.spoolWeight = spoolWeight
        self.remainingWeight = remainingWeight
        self.usedWeight = usedWeight
        self.location = location
        self.lotNumber = lotNumber
        self.comment = comment
        self.archived = archived
        self.extra = extra
    }

    enum CodingKeys: String, CodingKey {
        case price, location, comment, archived, extra
        case filamentID = "filament_id"
        case initialWeight = "initial_weight"
        case spoolWeight = "spool_weight"
        case remainingWeight = "remaining_weight"
        case usedWeight = "used_weight"
        case lotNumber = "lot_nr"
    }
}

/// `PATCH /api/v1/spool/{id}` (`SpoolUpdateParameters`). Only the fields that changed are sent,
/// so fields this app does not know about, and extra fields it does not touch, stay as they are.
public struct SpoolPatch: Encodable, Sendable, Equatable {
    public var filamentID: PatchField<Int> = .unchanged
    public var price: PatchField<Double> = .unchanged
    public var initialWeight: PatchField<Double> = .unchanged
    public var spoolWeight: PatchField<Double> = .unchanged
    public var remainingWeight: PatchField<Double> = .unchanged
    public var usedWeight: PatchField<Double> = .unchanged
    public var location: PatchField<String> = .unchanged
    public var lotNumber: PatchField<String> = .unchanged
    public var comment: PatchField<String> = .unchanged
    public var archived: PatchField<Bool> = .unchanged
    /// Spoolman merges these keys into the spool's extra fields; `.clear` removes one value.
    public var extra: PatchField<[String: ExtraChange]> = .unchanged

    public init() {}

    public static func archive(_ archived: Bool) -> SpoolPatch {
        var patch = SpoolPatch()
        patch.archived = .set(archived)
        return patch
    }

    public var isEmpty: Bool {
        filamentID.isUnchanged && price.isUnchanged && initialWeight.isUnchanged
            && spoolWeight.isUnchanged && remainingWeight.isUnchanged && usedWeight.isUnchanged
            && location.isUnchanged && lotNumber.isUnchanged && comment.isUnchanged
            && archived.isUnchanged && extra.isUnchanged
    }

    enum CodingKeys: String, CodingKey {
        case price, location, comment, archived, extra
        case filamentID = "filament_id"
        case initialWeight = "initial_weight"
        case spoolWeight = "spool_weight"
        case remainingWeight = "remaining_weight"
        case usedWeight = "used_weight"
        case lotNumber = "lot_nr"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(filamentID, forKey: .filamentID)
        try c.encode(price, forKey: .price)
        try c.encode(initialWeight, forKey: .initialWeight)
        try c.encode(spoolWeight, forKey: .spoolWeight)
        try c.encode(remainingWeight, forKey: .remainingWeight)
        try c.encode(usedWeight, forKey: .usedWeight)
        try c.encode(location, forKey: .location)
        try c.encode(lotNumber, forKey: .lotNumber)
        try c.encode(comment, forKey: .comment)
        try c.encode(archived, forKey: .archived)
        try c.encode(extra, forKey: .extra)
    }
}

/// `PATCH /api/v1/filament/{id}` or `PATCH /api/v1/vendor/{id}` that changes only extra fields.
/// Spoolman merges the keys into the entity's extra fields; `.clear` removes one value.
public struct ExtraPatch: Encodable, Sendable, Equatable {
    public var extra: [String: ExtraChange]

    public init(_ extra: [String: ExtraChange]) {
        self.extra = extra
    }
}

/// `PUT /api/v1/spool/{id}/use`: exactly one of weight (g) or length (mm). Negative puts
/// filament back.
public enum SpoolUse: Encodable, Sendable, Equatable {
    case weight(Double)
    case length(Double)

    enum CodingKeys: String, CodingKey {
        case useWeight = "use_weight"
        case useLength = "use_length"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .weight(let grams): try c.encode(grams, forKey: .useWeight)
        case .length(let millimetres): try c.encode(millimetres, forKey: .useLength)
        }
    }
}

/// `PUT /api/v1/spool/{id}/measure`: the gross weight on the scale (spool plus filament), in g.
public struct SpoolMeasure: Encodable, Sendable, Equatable {
    public var weight: Double
    public init(weight: Double) { self.weight = weight }
}
