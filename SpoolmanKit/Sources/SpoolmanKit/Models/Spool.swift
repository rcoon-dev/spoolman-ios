// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// One physical spool of filament (`Spool` in Spoolman's API).
///
/// `PUT /spool/{id}/use` and `/measure` leave out null fields instead of sending `null`, so
/// every optional decodes from a missing key too.
public struct Spool: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var registered: Date
    public var firstUsed: Date?
    public var lastUsed: Date?
    public var filament: Filament
    public var price: Double?
    /// Estimated remaining filament, in grams. Only set when an initial weight is known.
    public var remainingWeight: Double?
    /// Net filament weight when full, in grams.
    public var initialWeight: Double?
    /// Empty spool (tare) weight, in grams.
    public var spoolWeight: Double?
    /// Grams used so far.
    public var usedWeight: Double
    /// Estimated remaining length, in millimetres.
    public var remainingLength: Double?
    /// Millimetres used so far.
    public var usedLength: Double
    public var location: String?
    public var lotNumber: String?
    public var comment: String?
    public var archived: Bool
    /// Extra fields; every value is a JSON-encoded string.
    public var extra: [String: String]

    public init(id: Int, registered: Date = Date(timeIntervalSince1970: 0), firstUsed: Date? = nil,
                lastUsed: Date? = nil, filament: Filament, price: Double? = nil,
                remainingWeight: Double? = nil, initialWeight: Double? = nil,
                spoolWeight: Double? = nil, usedWeight: Double = 0, remainingLength: Double? = nil,
                usedLength: Double = 0, location: String? = nil, lotNumber: String? = nil,
                comment: String? = nil, archived: Bool = false, extra: [String: String] = [:]) {
        self.id = id
        self.registered = registered
        self.firstUsed = firstUsed
        self.lastUsed = lastUsed
        self.filament = filament
        self.price = price
        self.remainingWeight = remainingWeight
        self.initialWeight = initialWeight
        self.spoolWeight = spoolWeight
        self.usedWeight = usedWeight
        self.remainingLength = remainingLength
        self.usedLength = usedLength
        self.location = location
        self.lotNumber = lotNumber
        self.comment = comment
        self.archived = archived
        self.extra = extra
    }

    enum CodingKeys: String, CodingKey {
        case id, registered, filament, price, location, comment, archived, extra
        case firstUsed = "first_used"
        case lastUsed = "last_used"
        case remainingWeight = "remaining_weight"
        case initialWeight = "initial_weight"
        case spoolWeight = "spool_weight"
        case usedWeight = "used_weight"
        case remainingLength = "remaining_length"
        case usedLength = "used_length"
        case lotNumber = "lot_nr"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        registered = try c.spoolmanDate(.registered) ?? Date(timeIntervalSince1970: 0)
        firstUsed = try c.spoolmanDate(.firstUsed)
        lastUsed = try c.spoolmanDate(.lastUsed)
        filament = try c.decode(Filament.self, forKey: .filament)
        price = try c.decodeIfPresent(Double.self, forKey: .price)
        remainingWeight = try c.decodeIfPresent(Double.self, forKey: .remainingWeight)
        initialWeight = try c.decodeIfPresent(Double.self, forKey: .initialWeight)
        spoolWeight = try c.decodeIfPresent(Double.self, forKey: .spoolWeight)
        usedWeight = try c.decodeIfPresent(Double.self, forKey: .usedWeight) ?? 0
        remainingLength = try c.decodeIfPresent(Double.self, forKey: .remainingLength)
        usedLength = try c.decodeIfPresent(Double.self, forKey: .usedLength) ?? 0
        location = try c.decodeIfPresent(String.self, forKey: .location)
        lotNumber = try c.decodeIfPresent(String.self, forKey: .lotNumber)
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        extra = try c.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(SpoolmanDate.format(registered), forKey: .registered)
        try c.encodeIfPresent(firstUsed.map(SpoolmanDate.format), forKey: .firstUsed)
        try c.encodeIfPresent(lastUsed.map(SpoolmanDate.format), forKey: .lastUsed)
        try c.encode(filament, forKey: .filament)
        try c.encodeIfPresent(price, forKey: .price)
        try c.encodeIfPresent(remainingWeight, forKey: .remainingWeight)
        try c.encodeIfPresent(initialWeight, forKey: .initialWeight)
        try c.encodeIfPresent(spoolWeight, forKey: .spoolWeight)
        try c.encode(usedWeight, forKey: .usedWeight)
        try c.encodeIfPresent(remainingLength, forKey: .remainingLength)
        try c.encode(usedLength, forKey: .usedLength)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(lotNumber, forKey: .lotNumber)
        try c.encodeIfPresent(comment, forKey: .comment)
        try c.encode(archived, forKey: .archived)
        try c.encode(extra, forKey: .extra)
    }

    /// The net weight a full spool holds: the spool's own, else the filament's.
    public var effectiveInitialWeight: Double? {
        if let initialWeight, initialWeight > 0 { return initialWeight }
        if let weight = filament.weight, weight > 0 { return weight }
        return nil
    }

    /// The empty spool weight Spoolman's `/measure` subtracts: spool, then filament, then vendor.
    public var effectiveSpoolWeight: Double? {
        spoolWeight ?? filament.spoolWeight ?? filament.vendor?.emptySpoolWeight
    }

    /// Remaining fraction 0...1 for the bar, or nil when Spoolman cannot tell.
    public var remainingFraction: Double? {
        guard let remainingWeight, let initial = effectiveInitialWeight, initial > 0 else { return nil }
        return min(1, max(0, remainingWeight / initial))
    }

    /// What the scale should read now (remaining filament plus the empty spool), when known.
    public var expectedGrossWeight: Double? {
        guard let remainingWeight else { return nil }
        return remainingWeight + (effectiveSpoolWeight ?? 0)
    }
}
