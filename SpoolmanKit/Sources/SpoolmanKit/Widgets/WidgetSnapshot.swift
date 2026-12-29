// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// One spool as the widgets show it. Only display data: no server address, no credentials.
public struct WidgetSpool: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// "Vendor - Name", like the spool list.
    public var name: String
    public var filamentName: String?
    public var vendorName: String?
    public var material: String?
    /// First colour, normalised `RRGGBB` or `RRGGBBAA`.
    public var colorHex: String?
    public var remainingWeight: Double?
    /// Millimetres, as Spoolman stores it.
    public var remainingLength: Double?
    /// Remaining share of the initial weight, 0...1, when Spoolman can tell.
    public var remainingFraction: Double?
    public var archived: Bool

    public init(id: Int, name: String, filamentName: String? = nil, vendorName: String? = nil,
                material: String? = nil, colorHex: String? = nil, remainingWeight: Double? = nil,
                remainingLength: Double? = nil, remainingFraction: Double? = nil, archived: Bool = false) {
        self.id = id
        self.name = name
        self.filamentName = filamentName
        self.vendorName = vendorName
        self.material = material
        self.colorHex = colorHex
        self.remainingWeight = remainingWeight
        self.remainingLength = remainingLength
        self.remainingFraction = remainingFraction
        self.archived = archived
    }

    public init(spool: Spool) {
        let filament = spool.filament
        self.init(id: spool.id,
                  name: filament.displayName,
                  filamentName: filament.name,
                  vendorName: filament.vendor?.name,
                  material: filament.material,
                  colorHex: filament.colors.first,
                  remainingWeight: spool.remainingWeight,
                  remainingLength: spool.remainingLength,
                  remainingFraction: spool.remainingFraction,
                  archived: spool.archived)
    }

    /// Whole percent remaining, or nil when unknown.
    public var percent: Int? {
        guard let fraction = remainingFraction else { return nil }
        return Int((fraction * 100).rounded())
    }

    /// "#12 Vendor - Name".
    public var title: String { "#\(id) \(name)" }
}

/// The file the app writes into the shared App Group container and the widgets read.
///
/// It holds the selected server's spools (archived ones included, so a pinned spool that was
/// archived still shows) and when they were read. The widgets never use the network.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The saved server's id in the app (a UUID string), not its address.
    public var serverID: String
    public var serverName: String
    public var generatedAt: Date
    public var spools: [WidgetSpool]

    public init(schemaVersion: Int = WidgetSnapshot.currentSchemaVersion, serverID: String, serverName: String,
                generatedAt: Date, spools: [WidgetSpool]) {
        self.schemaVersion = schemaVersion
        self.serverID = serverID
        self.serverName = serverName
        self.generatedAt = generatedAt
        self.spools = spools
    }

    public static func make(serverID: String, serverName: String, spools: [Spool], now: Date) -> WidgetSnapshot {
        let entries = spools.map { WidgetSpool(spool: $0) }.sorted { $0.id < $1.id }
        return WidgetSnapshot(serverID: serverID, serverName: serverName, generatedAt: now, spools: entries)
    }

    public func spool(_ id: Int) -> WidgetSpool? {
        spools.first { $0.id == id }
    }

    /// Spools offered in the pinned-spool picker: active ones first, then by name.
    public var pickerSpools: [WidgetSpool] {
        spools.sorted { a, b in
            if a.archived != b.archived { return !a.archived }
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            return a.id < b.id
        }
    }

    /// The active spools with the least filament left, by remaining share, then remaining
    /// weight. Spools whose remaining share is unknown come after those with one, ordered by
    /// remaining weight; spools with neither are left out.
    public func lowestSpools(limit: Int) -> [WidgetSpool] {
        let active = spools.filter { spool in
            !spool.archived && (spool.remainingFraction != nil || spool.remainingWeight != nil)
        }
        let sorted = active.sorted { a, b in
            switch (a.remainingFraction, b.remainingFraction) {
            case let (x?, y?):
                if x != y { return x < y }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            let wa = a.remainingWeight ?? .infinity
            let wb = b.remainingWeight ?? .infinity
            if wa != wb { return wa < wb }
            return a.id < b.id
        }
        return Array(sorted.prefix(max(0, limit)))
    }

    /// Same content apart from `generatedAt`.
    public func hasSameContent(as other: WidgetSnapshot) -> Bool {
        serverID == other.serverID && serverName == other.serverName && spools == other.spools
            && schemaVersion == other.schemaVersion
    }

    /// Sample data for widget placeholders and previews.
    public static let preview: WidgetSnapshot = {
        let spools = [
            WidgetSpool(id: 3, name: "ELEGOO - PLA Black", filamentName: "PLA Black", vendorName: "ELEGOO",
                        material: "PLA", colorHex: "1C1C1C", remainingWeight: 812, remainingLength: 270_000,
                        remainingFraction: 0.81),
            WidgetSpool(id: 7, name: "ELEGOO - PETG White", filamentName: "PETG White", vendorName: "ELEGOO",
                        material: "PETG", colorHex: "F2F2F2", remainingWeight: 143, remainingLength: 47_000,
                        remainingFraction: 0.14),
            WidgetSpool(id: 9, name: "Prusament - PLA Orange", filamentName: "PLA Orange", vendorName: "Prusament",
                        material: "PLA", colorHex: "F28C28", remainingWeight: 455, remainingLength: 150_000,
                        remainingFraction: 0.46),
            WidgetSpool(id: 12, name: "Wood PLA", filamentName: "Wood PLA", material: "PLA",
                        colorHex: "8B5A2B", remainingWeight: 260, remainingLength: 80_000,
                        remainingFraction: 0.33),
        ]
        return WidgetSnapshot(serverID: "preview", serverName: "Spoolman",
                              generatedAt: Date(timeIntervalSince1970: 1_797_000_000), spools: spools)
    }()
}

/// Text the widgets show, kept in the Kit so it is tested on Linux.
public enum WidgetText {
    /// "812 g", "1.2 kg", or "–" when unknown.
    public static func remaining(_ spool: WidgetSpool) -> String {
        guard let weight = spool.remainingWeight else { return "\u{2013}" }
        return SpoolmanFormat.weight(weight)
    }

    /// "81%", or "–" when unknown.
    public static func percent(_ spool: WidgetSpool) -> String {
        guard let percent = spool.percent else { return "\u{2013}" }
        return "\(percent)%"
    }

    /// "288 m", or nil when unknown.
    public static func length(_ spool: WidgetSpool) -> String? {
        guard let length = spool.remainingLength else { return nil }
        return SpoolmanFormat.length(length)
    }

    /// After this long without a new snapshot the widgets mark their data as old.
    public static let staleAfter: TimeInterval = 6 * 60 * 60

    public static func isStale(generatedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(generatedAt) >= staleAfter
    }

    /// "Updated just now", "Updated 5 min ago", "Updated 3 hr ago", "Updated 2 days ago".
    public static func updated(generatedAt: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(generatedAt))
        if seconds < 60 { return "Updated just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "Updated \(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "Updated \(hours) hr ago" }
        let days = hours / 24
        return days == 1 ? "Updated 1 day ago" : "Updated \(days) days ago"
    }

    /// Short form for small widgets: "now", "5m", "3h", "2d".
    public static func updatedShort(generatedAt: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(generatedAt))
        if seconds < 60 { return "now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }
}

/// Links from the widgets into the app: `spoolman://spool/<id>?server=<saved server id>`.
public enum SpoolDeepLink {
    public static let scheme = "spoolman"

    public struct Target: Hashable, Sendable {
        public var spoolID: Int
        public var serverID: String?

        public init(spoolID: Int, serverID: String? = nil) {
            self.spoolID = spoolID
            self.serverID = serverID
        }
    }

    public static func url(spoolID: Int, serverID: String?) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "spool"
        components.path = "/\(spoolID)"
        if let serverID, !serverID.isEmpty {
            components.queryItems = [URLQueryItem(name: "server", value: serverID)]
        }
        // Built from plain pieces, so this cannot fail.
        return components.url ?? URL(string: "\(scheme)://spool/\(spoolID)")!
    }

    /// The spool list, for widgets that show no single spool.
    public static var listURL: URL { URL(string: "\(scheme)://spools")! }

    public static func isListURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host?.lowercased() == "spools"
    }

    /// Nil for links that are not a spool link.
    public static func parse(_ url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "spool" else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == 1, let id = Int(parts[0]), id > 0 else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let server = items.first { $0.name == "server" }?.value
        return Target(spoolID: id, serverID: (server?.isEmpty ?? true) ? nil : server)
    }
}
