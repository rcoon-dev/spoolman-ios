// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// How a multi-colour filament's colours run (`multi_color_direction`). Open, so a value a newer
/// Spoolman adds still decodes.
public struct MultiColorDirection: RawRepresentable, Codable, Hashable, Sendable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// Several colours side by side along the strand (dual or tri-colour "coextruded").
    public static let coaxial = MultiColorDirection(rawValue: "coaxial")
    /// Colours change along the length (gradient or rainbow).
    public static let longitudinal = MultiColorDirection(rawValue: "longitudinal")

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// A filament type (`Filament` in Spoolman's API). Spools point at one.
public struct Filament: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var registered: Date
    public var name: String?
    public var vendor: Vendor?
    public var material: String?
    public var price: Double?
    /// g/cm³.
    public var density: Double
    /// mm.
    public var diameter: Double
    /// Net filament weight of a full spool, in grams.
    public var weight: Double?
    /// Empty spool weight, in grams.
    public var spoolWeight: Double?
    public var articleNumber: String?
    public var comment: String?
    /// °C.
    public var settingsExtruderTemp: Int?
    /// °C.
    public var settingsBedTemp: Int?
    /// `RRGGBB` or `RRGGBBAA`, no `#`.
    public var colorHex: String?
    /// Comma-separated hex colours for multi-colour filaments.
    public var multiColorHexes: String?
    public var multiColorDirection: MultiColorDirection?
    public var externalID: String?
    public var extra: [String: String]

    public init(id: Int, registered: Date = Date(timeIntervalSince1970: 0), name: String? = nil,
                vendor: Vendor? = nil, material: String? = nil, price: Double? = nil,
                density: Double = 1.24, diameter: Double = 1.75, weight: Double? = nil,
                spoolWeight: Double? = nil, articleNumber: String? = nil, comment: String? = nil,
                settingsExtruderTemp: Int? = nil, settingsBedTemp: Int? = nil,
                colorHex: String? = nil, multiColorHexes: String? = nil,
                multiColorDirection: MultiColorDirection? = nil, externalID: String? = nil,
                extra: [String: String] = [:]) {
        self.id = id
        self.registered = registered
        self.name = name
        self.vendor = vendor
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
        self.externalID = externalID
        self.extra = extra
    }

    enum CodingKeys: String, CodingKey {
        case id, registered, name, vendor, material, price, density, diameter, weight, comment, extra
        case spoolWeight = "spool_weight"
        case articleNumber = "article_number"
        case settingsExtruderTemp = "settings_extruder_temp"
        case settingsBedTemp = "settings_bed_temp"
        case colorHex = "color_hex"
        case multiColorHexes = "multi_color_hexes"
        case multiColorDirection = "multi_color_direction"
        case externalID = "external_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        registered = try c.spoolmanDate(.registered) ?? Date(timeIntervalSince1970: 0)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        vendor = try c.decodeIfPresent(Vendor.self, forKey: .vendor)
        material = try c.decodeIfPresent(String.self, forKey: .material)
        price = try c.decodeIfPresent(Double.self, forKey: .price)
        density = try c.decodeIfPresent(Double.self, forKey: .density) ?? 1.24
        diameter = try c.decodeIfPresent(Double.self, forKey: .diameter) ?? 1.75
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
        spoolWeight = try c.decodeIfPresent(Double.self, forKey: .spoolWeight)
        articleNumber = try c.decodeIfPresent(String.self, forKey: .articleNumber)
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        settingsExtruderTemp = try c.decodeIfPresent(Int.self, forKey: .settingsExtruderTemp)
        settingsBedTemp = try c.decodeIfPresent(Int.self, forKey: .settingsBedTemp)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        multiColorHexes = try c.decodeIfPresent(String.self, forKey: .multiColorHexes)
        multiColorDirection = try c.decodeIfPresent(MultiColorDirection.self, forKey: .multiColorDirection)
        externalID = try c.decodeIfPresent(String.self, forKey: .externalID)
        extra = try c.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(SpoolmanDate.format(registered), forKey: .registered)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(vendor, forKey: .vendor)
        try c.encodeIfPresent(material, forKey: .material)
        try c.encodeIfPresent(price, forKey: .price)
        try c.encode(density, forKey: .density)
        try c.encode(diameter, forKey: .diameter)
        try c.encodeIfPresent(weight, forKey: .weight)
        try c.encodeIfPresent(spoolWeight, forKey: .spoolWeight)
        try c.encodeIfPresent(articleNumber, forKey: .articleNumber)
        try c.encodeIfPresent(comment, forKey: .comment)
        try c.encodeIfPresent(settingsExtruderTemp, forKey: .settingsExtruderTemp)
        try c.encodeIfPresent(settingsBedTemp, forKey: .settingsBedTemp)
        try c.encodeIfPresent(colorHex, forKey: .colorHex)
        try c.encodeIfPresent(multiColorHexes, forKey: .multiColorHexes)
        try c.encodeIfPresent(multiColorDirection, forKey: .multiColorDirection)
        try c.encodeIfPresent(externalID, forKey: .externalID)
        try c.encode(extra, forKey: .extra)
    }

    /// The colours to paint, in order: the multi-colour list when set, else `color_hex`.
    /// Each is normalised to upper-case `RRGGBB` or `RRGGBBAA`; bad entries are dropped.
    public var colors: [String] {
        let source = (multiColorHexes?.isEmpty == false ? multiColorHexes : colorHex) ?? ""
        return source.split(separator: ",").compactMap { HexColor.normalize(String($0)) }
    }
}
