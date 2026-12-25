// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

extension Filament {
    /// "Vendor - Name" like Spoolman's web client, or the part that is set, or "Filament #3".
    public var displayName: String {
        let name = self.name?.trimmingCharacters(in: .whitespaces) ?? ""
        let vendor = self.vendor?.name.trimmingCharacters(in: .whitespaces) ?? ""
        switch (vendor.isEmpty, name.isEmpty) {
        case (false, false): return "\(vendor) - \(name)"
        case (false, true): return vendor
        case (true, false): return name
        case (true, true): return "Filament #\(id)"
        }
    }

    /// "PLA · 1.75 mm" and the like, for list subtitles.
    public var materialSummary: String {
        [material, SpoolmanFormat.diameter(diameter)].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

extension Spool {
    /// "#12 Vendor - Name".
    public var title: String { "#\(id) \(filament.displayName)" }

    /// The text search looks at.
    var searchableText: [String] {
        [String(id), "#\(id)", filament.name, filament.vendor?.name, filament.material, location, lotNumber,
         comment, filament.articleNumber].compactMap { $0 }
    }
}

/// How the spool list is sorted.
public enum SpoolSort: String, CaseIterable, Identifiable, Sendable {
    case newest, lastUsed, leastRemaining, name, location

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newest: return "Newest"
        case .lastUsed: return "Last used"
        case .leastRemaining: return "Least remaining"
        case .name: return "Filament"
        case .location: return "Location"
        }
    }
}

/// The spool list's search, filters, and sort, applied on the device to the full list.
public struct SpoolFilter: Equatable, Sendable {
    /// Words that must all appear in the spool's id, filament, vendor, material, location, lot,
    /// article number, or comment.
    public var search = ""
    public var showArchived = false
    /// A material to match, case-insensitive; nil for all.
    public var material: String?
    /// A vendor name to match, case-insensitive; nil for all.
    public var vendor: String?
    /// A location to match; `""` for spools with no location; nil for all.
    public var location: String?
    public var sort: SpoolSort = .newest

    public init(search: String = "", showArchived: Bool = false, material: String? = nil,
                vendor: String? = nil, location: String? = nil, sort: SpoolSort = .newest) {
        self.search = search
        self.showArchived = showArchived
        self.material = material
        self.vendor = vendor
        self.location = location
        self.sort = sort
    }

    /// Whether anything beyond the default view is set (for a "Clear filters" button).
    public var isFiltering: Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty || material != nil || vendor != nil
            || location != nil
    }

    public func matches(_ spool: Spool) -> Bool {
        if spool.archived && !showArchived { return false }
        if let material, (spool.filament.material ?? "").caseInsensitiveCompare(material) != .orderedSame {
            return false
        }
        if let vendor, (spool.filament.vendor?.name ?? "").caseInsensitiveCompare(vendor) != .orderedSame {
            return false
        }
        if let location, (spool.location ?? "") != location { return false }
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = spool.searchableText
        return words.allSatisfy { word in
            haystack.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    public func apply(_ spools: [Spool]) -> [Spool] {
        spools.filter(matches).sorted(by: sort.areInIncreasingOrder)
    }
}

extension SpoolSort {
    /// Ties fall back to newest first, so the order is stable.
    func areInIncreasingOrder(_ a: Spool, _ b: Spool) -> Bool {
        switch self {
        case .newest:
            return a.id > b.id
        case .lastUsed:
            switch (a.lastUsed, b.lastUsed) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.id > b.id
            }
        case .leastRemaining:
            switch (a.remainingWeight, b.remainingWeight) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.id > b.id
            }
        case .name:
            let order = a.filament.displayName.localizedStandardCompare(b.filament.displayName)
            return order == .orderedSame ? a.id > b.id : order == .orderedAscending
        case .location:
            let x = a.location ?? "", y = b.location ?? ""
            if x.isEmpty != y.isEmpty { return !x.isEmpty }
            let order = x.localizedStandardCompare(y)
            return order == .orderedSame ? a.id > b.id : order == .orderedAscending
        }
    }
}

/// Totals for the visible spools, for the list footer.
public struct SpoolTotals: Equatable, Sendable {
    public var count: Int
    public var remainingWeight: Double
    public var remainingLength: Double

    public init(_ spools: [Spool]) {
        count = spools.count
        remainingWeight = spools.compactMap(\.remainingWeight).reduce(0, +)
        remainingLength = spools.compactMap(\.remainingLength).reduce(0, +)
    }

    public var summary: String {
        let noun = count == 1 ? "spool" : "spools"
        return "\(count) \(noun), \(SpoolmanFormat.weight(remainingWeight)) left"
    }
}
