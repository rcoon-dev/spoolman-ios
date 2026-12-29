// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Details of a filament imported from the external catalog. Empty for a manually entered one.
public struct FilamentImportDetails: Equatable, Sendable {
    /// ID in the external catalog, sent as `external_id`.
    public var externalID: String?
    /// Comma-separated colours; blank for a single-colour filament.
    public var multiColorHexes = ""
    public var multiColorDirection: MultiColorDirection?

    public init() {}
}

public enum ExternalVendorMatch: Equatable, Sendable {
    case existing(Vendor)
    case missing(String)
    case none
}

extension ExternalFilament {
    /// Matches manufacturers to vendors, ignoring case and surrounding or repeated whitespace.
    /// An exact spelling wins when the server has several vendors with equivalent names.
    public func vendorMatch(_ vendors: [Vendor]) -> ExternalVendorMatch {
        let wanted = ExternalFilamentSearch.normalized(manufacturer)
        guard !wanted.isEmpty else { return .none }
        func key(_ text: String) -> String { ExternalFilamentSearch.normalized(text).lowercased() }
        let matches = vendors.filter { key($0.name) == key(wanted) }
        let exact = matches.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == wanted }
            ?? matches.first
        if let exact {
            return .existing(exact)
        }
        return .missing(wanted)
    }

    /// The filament already linked to this catalog entry, if any.
    public func existingFilament(in filaments: [Filament]) -> Filament? {
        filaments.first { $0.externalID == id }
    }

    /// A matched vendor is used. Otherwise the vendor is left unset until the user chooses
    /// whether to create it (`vendor` argument). Nothing is sent to the server here.
    public func draft(vendors: [Vendor], vendor: VendorChoice? = nil,
                      replacing current: FilamentDraft = FilamentDraft()) -> FilamentDraft {
        var result = current
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.material = material.trimmingCharacters(in: .whitespacesAndNewlines)
        result.density = Self.exact(density)
        result.diameter = Self.exact(diameter)
        result.weight = Self.exact(weight)
        result.spoolWeight = Self.exact(spoolWeight)
        result.extruderTemp = extruderTemp.map(String.init) ?? ""
        result.bedTemp = bedTemp.map(String.init) ?? ""
        result.colorHex = ""
        result.imported = FilamentImportDetails()
        result.imported.externalID = id

        // The catalog supplies no price or article number: keep the user's entries for review.
        let multi = (colorHexes ?? []).compactMap { FormNumber.text($0) }
            .map { HexColor.normalize($0) ?? $0 }
        if multi.count > 1 {
            result.imported.multiColorHexes = multi.joined(separator: ",")
            result.imported.multiColorDirection = multiColorDirection
        } else if let single = multi.first {
            result.colorHex = single
        } else if let single = colorHex.flatMap({ FormNumber.text($0) }) {
            result.colorHex = HexColor.normalize(single) ?? single
        }

        if let vendor {
            result.vendor = vendor
        } else if case .existing(let found) = vendorMatch(vendors) {
            result.vendor = .existing(found.id)
        } else {
            result.vendor = .none
        }
        return result
    }

    public static func numberText(_ value: Double) -> String { exact(value) }

    /// Catalog numbers keep their full precision (some densities have four decimals).
    static func exact(_ value: Double?) -> String {
        guard let value else { return "" }
        let short = FormNumber.field(value)
        if Double(short) == value { return short }
        var text = String(value)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text
    }
}

extension FilamentDraft {
    /// Whether importing would replace filament details the user already entered.
    public var hasFilamentDetails: Bool {
        let blank = FilamentDraft()
        return name != blank.name || vendor != blank.vendor || material != blank.material
            || density != blank.density || diameter != blank.diameter || weight != blank.weight
            || spoolWeight != blank.spoolWeight || colorHex != blank.colorHex
            || extruderTemp != blank.extruderTemp || bedTemp != blank.bedTemp
            || imported != blank.imported
    }

    /// Editing the material by hand also fills typical density and temperatures, as before.
    public mutating func setMaterial(_ value: String) {
        guard value != material else { return }
        let old = material
        material = value
        applyMaterialDefaults(previous: old)
    }

    /// Leave multiple colours and edit a single colour (or no colour) instead.
    public mutating func useSingleColor() {
        let first = imported.multiColorHexes.split(separator: ",").first.map(String.init) ?? ""
        colorHex = HexColor.normalize(first) ?? ""
        imported.multiColorHexes = ""
        imported.multiColorDirection = nil
    }

    public var hasMultipleColors: Bool {
        FormNumber.text(imported.multiColorHexes) != nil || imported.multiColorDirection != nil
    }

    /// Adds imported colours and the catalog ID to the create request.
    func applyImport(to body: inout FilamentCreate, problems: inout [String]) {
        body.externalID = imported.externalID
        guard hasMultipleColors else { return }
        let parts = imported.multiColorHexes.split(separator: ",", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        let normalized = parts.compactMap { HexColor.normalize($0) }
        if parts.count < 2 || normalized.count != parts.count {
            problems.append("Multiple colours must be at least two hex codes separated by commas, like FF8800,2244AA.")
            return
        }
        if body.colorHex != nil {
            problems.append("Use either a single colour or multiple colours, not both.")
        }
        guard let direction = imported.multiColorDirection,
              direction == .coaxial || direction == .longitudinal else {
            problems.append("Choose how the colours run along the filament.")
            return
        }
        body.multiColorHexes = normalized.joined(separator: ",")
        body.multiColorDirection = direction
    }
}
