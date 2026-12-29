// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

public enum CatalogFilamentSort: String, CaseIterable, Identifiable, Sendable {
    case name, vendor, material, newest, price

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .name: return "Name"
        case .vendor: return "Vendor"
        case .material: return "Material"
        case .newest: return "Newest"
        case .price: return "Price"
        }
    }
}

public enum CatalogVendorSort: String, CaseIterable, Identifiable, Sendable {
    case name, newest, mostFilaments

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .name: return "Name"
        case .newest: return "Newest"
        case .mostFilaments: return "Most filaments"
        }
    }
}

enum CatalogSearch {
    static func matches(_ search: String, _ fields: [String?]) -> Bool {
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.isEmpty { return true }
        let haystack = fields.compactMap { $0 }
        return words.allSatisfy { word in
            haystack.contains { text in
                text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// Empty values last; ties newest first.
    static func compare(_ a: String?, _ b: String?, aID: Int, bID: Int) -> Bool? {
        let x = a?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let y = b?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if x.isEmpty != y.isEmpty { return !x.isEmpty }
        let order = x.localizedStandardCompare(y)
        if order == .orderedSame { return nil }
        return order == .orderedAscending
    }

    static func tie(_ a: Int, _ b: Int) -> Bool { a > b }
}

extension Filament {
    /// The filament list already shows the vendor separately.
    public var catalogName: String {
        if let name = FormNumber.text(name ?? "") { return name }
        if let material = FormNumber.text(material ?? "") { return material }
        return "Filament #\(id)"
    }
}

public struct CatalogFilamentFilter: Equatable, Sendable {
    public var search = ""
    public var material: String?
    /// Vendor id; -1 for filaments without a vendor; nil for all.
    public var vendorID: Int?
    public var sort: CatalogFilamentSort = .name

    public init() {}

    public var isFiltering: Bool {
        FormNumber.text(search) != nil || material != nil || vendorID != nil
    }

    public mutating func clear() {
        search = ""
        material = nil
        vendorID = nil
    }

    public func apply(_ filaments: [Filament]) -> [Filament] {
        let matching = filaments.filter { filament in
            if let material,
               (filament.material ?? "").caseInsensitiveCompare(material) != .orderedSame {
                return false
            }
            if let vendorID, (filament.vendor?.id ?? -1) != vendorID { return false }
            var colors: [String?] = []
            for color in filament.colors {
                colors.append(color)
                colors.append("#" + color)
            }
            let fields: [String?] = [
                filament.name, filament.vendor?.name, filament.material, filament.articleNumber,
                filament.comment, String(filament.id), "#\(filament.id)",
            ]
            return CatalogSearch.matches(search, fields + colors)
        }
        return matching.sorted { a, b in
            ordered(a, b)
        }
    }

    private func ordered(_ a: Filament, _ b: Filament) -> Bool {
        switch sort {
        case .name:
            if let result = CatalogSearch.compare(a.name, b.name, aID: a.id, bID: b.id) { return result }
        case .vendor:
            if let result = CatalogSearch.compare(a.vendor?.name, b.vendor?.name, aID: a.id, bID: b.id) {
                return result
            }
            if let result = CatalogSearch.compare(a.name, b.name, aID: a.id, bID: b.id) { return result }
        case .material:
            if let result = CatalogSearch.compare(a.material, b.material, aID: a.id, bID: b.id) { return result }
            if let result = CatalogSearch.compare(a.name, b.name, aID: a.id, bID: b.id) { return result }
        case .price:
            switch (a.price, b.price) {
            case let (x?, y?):
                if x != y { return x < y }
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            case (nil, nil):
                break
            }
        case .newest:
            break
        }
        return CatalogSearch.tie(a.id, b.id)
    }

    /// Distinct materials, in alphabetical order.
    public static func materials(_ filaments: [Filament]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for filament in filaments {
            guard let material = FormNumber.text(filament.material ?? "") else { continue }
            if seen.insert(material.lowercased()).inserted { result.append(material) }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Drops a filter whose vendor or material no longer exists after a refresh.
    public mutating func reconcile(filaments: [Filament], vendors: [Vendor]) {
        if let vendorID, vendorID != -1, !vendors.contains(where: { $0.id == vendorID }) {
            self.vendorID = nil
        }
        if let material {
            let available = Self.materials(filaments)
            if !available.contains(where: { $0.caseInsensitiveCompare(material) == .orderedSame }) {
                self.material = nil
            }
        }
    }
}

public struct CatalogVendorFilter: Equatable, Sendable {
    public var search = ""
    public var sort: CatalogVendorSort = .name

    public init() {}

    public static func filamentCounts(_ filaments: [Filament]) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for filament in filaments {
            if let id = filament.vendor?.id { counts[id, default: 0] += 1 }
        }
        return counts
    }

    public func apply(_ vendors: [Vendor], filaments: [Filament]) -> [Vendor] {
        let counts = Self.filamentCounts(filaments)
        var products: [Int: [String?]] = [:]
        for filament in filaments {
            if let id = filament.vendor?.id {
                products[id, default: []].append(filament.name)
                products[id, default: []].append(filament.material)
            }
        }
        let matching = vendors.filter { vendor in
            let fields: [String?] = [vendor.name, vendor.comment, String(vendor.id), "#\(vendor.id)"]
            return CatalogSearch.matches(search, fields + (products[vendor.id] ?? []))
        }
        return matching.sorted { a, b in
            if sort == .newest { return a.id > b.id }
            if sort == .mostFilaments {
                let x = counts[a.id] ?? 0
                let y = counts[b.id] ?? 0
                if x != y { return x > y }
            }
            if let result = CatalogSearch.compare(a.name, b.name, aID: a.id, bID: b.id) { return result }
            return a.id > b.id
        }
    }
}
