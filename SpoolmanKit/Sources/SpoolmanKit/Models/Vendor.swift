// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// A filament manufacturer (`Vendor` in Spoolman's API).
public struct Vendor: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var registered: Date
    public var name: String
    public var comment: String?
    /// Weight of an empty spool from this vendor, in grams.
    public var emptySpoolWeight: Double?
    public var externalID: String?
    /// Extra fields; every value is a JSON-encoded string (`"\"abc\""`, `"12"`, `"true"`).
    public var extra: [String: String]

    public init(id: Int, registered: Date = Date(timeIntervalSince1970: 0), name: String,
                comment: String? = nil, emptySpoolWeight: Double? = nil, externalID: String? = nil,
                extra: [String: String] = [:]) {
        self.id = id
        self.registered = registered
        self.name = name
        self.comment = comment
        self.emptySpoolWeight = emptySpoolWeight
        self.externalID = externalID
        self.extra = extra
    }

    enum CodingKeys: String, CodingKey {
        case id, registered, name, comment, extra
        case emptySpoolWeight = "empty_spool_weight"
        case externalID = "external_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        registered = try c.spoolmanDate(.registered) ?? Date(timeIntervalSince1970: 0)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        emptySpoolWeight = try c.decodeIfPresent(Double.self, forKey: .emptySpoolWeight)
        externalID = try c.decodeIfPresent(String.self, forKey: .externalID)
        extra = try c.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(SpoolmanDate.format(registered), forKey: .registered)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(comment, forKey: .comment)
        try c.encodeIfPresent(emptySpoolWeight, forKey: .emptySpoolWeight)
        try c.encodeIfPresent(externalID, forKey: .externalID)
        try c.encode(extra, forKey: .extra)
    }
}
