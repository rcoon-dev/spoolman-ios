// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Text typed into a form: nil when blank, a problem when it does not parse.
public enum FormNumber {
    static func optional(_ text: String, _ label: String, min: Double = 0,
                         problems: inout [String]) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard let value = SpoolmanFormat.parseNumber(trimmed) else {
            problems.append("\(label) is not a number.")
            return nil
        }
        if value < min {
            problems.append("\(label) can't be below \(SpoolmanFormat.grams(min)).")
            return nil
        }
        return value
    }

    static func optionalInt(_ text: String, _ label: String, problems: inout [String]) -> Int? {
        guard let value = optional(text, label, problems: &problems) else { return nil }
        guard value == value.rounded() else {
            problems.append("\(label) must be a whole number.")
            return nil
        }
        return Int(value)
    }

    static func text(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A number for a text field: "1000", "12.5".
    public static func field(_ value: Double?) -> String {
        value.map { SpoolmanFormat.trimmed($0, maxDecimals: 3) } ?? ""
    }
}

/// Who makes a new filament.
public enum VendorChoice: Hashable, Sendable {
    case none
    case existing(Int)
    /// A vendor to create first, by name.
    case new(String)
}

/// The vendor and filament part of the create form, for a filament that is not in Spoolman yet.
public struct FilamentDraft: Equatable, Sendable {
    public var imported = FilamentImportDetails()
    public var name = ""
    public var vendor: VendorChoice = .none
    public var material = ""
    public var density = ""
    public var diameter = "1.75"
    /// Net filament weight of a full spool, g.
    public var weight = "1000"
    /// Empty spool weight, g.
    public var spoolWeight = ""
    /// `RRGGBB`, with or without `#`.
    public var colorHex = ""
    public var priceContext = PriceInputContext()
    public var extruderTemp = ""
    public var bedTemp = ""
    public var price = ""
    public var articleNumber = ""
    /// Extra fields of the new filament.
    public var extra = ExtraFieldsDraft(fields: [], mode: .create)
    /// Extra fields of the new vendor, when the vendor is new too.
    public var vendorExtra = ExtraFieldsDraft(fields: [], mode: .create)

    public init() {}

    /// Fills density and temperatures from the material. Call when the material changes, with
    /// the material before the change: fields that are blank, or still hold the previous
    /// material's typical values, are replaced; values the user typed are kept.
    public mutating func applyMaterialDefaults(previous: String = "") {
        let old = MaterialDefaults.values(for: previous)
        let new = MaterialDefaults.values(for: material)
        func replaceable(_ text: String, _ oldValue: String?) -> Bool {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || (oldValue != nil && trimmed == oldValue)
        }
        if replaceable(density, old.map { FormNumber.field($0.density) }) {
            density = new.map { FormNumber.field($0.density) } ?? ""
        }
        if replaceable(extruderTemp, old?.extruderTemp.map(String.init)) {
            extruderTemp = new?.extruderTemp.map(String.init) ?? ""
        }
        if replaceable(bedTemp, old?.bedTemp.map(String.init)) {
            bedTemp = new?.bedTemp.map(String.init) ?? ""
        }
    }

    /// What is wrong, in form order; empty when it can be sent.
    public var problems: [String] {
        var problems: [String] = []
        _ = build(vendorID: nil, problems: &problems)
        problems += extra.problems
        if case .new = vendor { problems += vendorExtra.problems }
        return problems
    }

    /// The body for `POST /filament`, given the vendor's id once it exists.
    public func request(vendorID: Int?) throws -> FilamentCreate {
        var problems: [String] = []
        var body = build(vendorID: vendorID, problems: &problems)
        problems += extra.problems
        if case .new = vendor { problems += vendorExtra.problems }
        if let first = problems.first { throw DraftError.invalid(first) }
        body.extra = try extra.createValues()
        return body
    }

    private func build(vendorID: Int?, problems: inout [String]) -> FilamentCreate {
        if case .new(let name) = vendor, FormNumber.text(name) == nil {
            problems.append("Enter the new vendor's name.")
        }
        if FormNumber.text(name) == nil && FormNumber.text(material) == nil {
            problems.append("Enter a filament name or material.")
        }
        let density = FormNumber.optional(self.density, "Density", problems: &problems)
        if let density, density <= 0 { problems.append("Density must be above 0.") }
        let diameter = FormNumber.optional(self.diameter, "Diameter", problems: &problems)
        if diameter == nil, FormNumber.text(self.diameter) == nil { problems.append("Enter the diameter.") }
        if let diameter, diameter <= 0 { problems.append("Diameter must be above 0.") }
        let weight = FormNumber.optional(self.weight, "Filament weight", problems: &problems)
        let spoolWeight = FormNumber.optional(self.spoolWeight, "Empty spool weight", problems: &problems)
        let extruder = FormNumber.optionalInt(extruderTemp, "Nozzle temperature", problems: &problems)
        let bed = FormNumber.optionalInt(bedTemp, "Bed temperature", problems: &problems)
        let price = priceContext.read(self.price, problems: &problems)
        var color: String?
        if let text = FormNumber.text(colorHex) {
            color = HexColor.normalize(text)
            if color == nil { problems.append("Colour must be a hex code like FF8800.") }
        }
        var resolvedVendor = vendorID
        if case .existing(let id) = vendor { resolvedVendor = id }
        var body = FilamentCreate(
            name: FormNumber.text(name), vendorID: resolvedVendor, material: FormNumber.text(material),
            price: price, density: density ?? MaterialDefaults.values(for: material)?.density
                ?? MaterialDefaults.fallbackDensity,
            diameter: diameter ?? 1.75, weight: weight, spoolWeight: spoolWeight,
            articleNumber: FormNumber.text(articleNumber), settingsExtruderTemp: extruder,
            settingsBedTemp: bed, colorHex: color
        )
        applyImport(to: &body, problems: &problems)
        return body
    }
}

public enum DraftError: Error, Equatable, LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

/// Which filament a spool is of.
public enum FilamentChoice: Equatable, Sendable {
    case existing(Int)
    case new(FilamentDraft)
}

/// How full a new spool is.
public enum StartingAmount: String, CaseIterable, Identifiable, Sendable {
    /// Unopened: nothing used.
    case full
    /// Weighed or estimated: this much filament left.
    case remaining
    /// This much already used.
    case used

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .full: return "Full"
        case .remaining: return "Remaining"
        case .used: return "Used"
        }
    }
}

/// The add-spool form. Blank weights fall back to the filament's in Spoolman.
public struct SpoolDraft: Equatable, Sendable {
    public var filament: FilamentChoice?
    public var priceContext = PriceInputContext()
    public var startingAmount: StartingAmount = .full
    /// Filament left (for `.remaining`) or used (for `.used`), g.
    public var amount = ""
    /// Net filament weight when full; blank uses the filament's.
    public var initialWeight = ""
    /// Empty spool weight; blank uses the filament's, then the vendor's.
    public var spoolWeight = ""
    public var price = ""
    public var location = ""
    public var lotNumber = ""
    public var comment = ""
    /// Extra fields of the new spool.
    public var extra = ExtraFieldsDraft(fields: [], mode: .create)

    public init(filament: FilamentChoice? = nil) {
        self.filament = filament
    }

    /// Problems with the spool fields and the new filament, if any. `filamentWeight` is the
    /// chosen existing filament's net weight, to check a remaining amount against.
    public func problems(filamentWeight: Double? = nil) -> [String] {
        var problems: [String] = []
        switch filament {
        case nil: problems.append("Choose a filament.")
        case .new(let draft): problems += draft.problems
        case .existing: break
        }
        _ = build(filamentID: 0, filamentWeight: filamentWeight, problems: &problems)
        problems += extra.problems
        return problems
    }

    /// The body for `POST /spool` once the filament exists.
    public func request(filamentID: Int, filamentWeight: Double? = nil) throws -> SpoolCreate {
        var problems: [String] = []
        var body = build(filamentID: filamentID, filamentWeight: filamentWeight, problems: &problems)
        problems += extra.problems
        if let first = problems.first { throw DraftError.invalid(first) }
        body.extra = try extra.createValues()
        return body
    }

    private func build(filamentID: Int, filamentWeight: Double?, problems: inout [String]) -> SpoolCreate {
        let initial = FormNumber.optional(initialWeight, "Initial weight", problems: &problems)
        let tare = FormNumber.optional(spoolWeight, "Empty spool weight", problems: &problems)
        let price = priceContext.read(self.price, problems: &problems)
        var remaining: Double?
        var used: Double?
        switch startingAmount {
        case .full:
            break
        case .remaining, .used:
            let label = startingAmount == .remaining ? "Remaining weight" : "Used weight"
            let value = FormNumber.optional(amount, label, problems: &problems)
            if value == nil, FormNumber.text(amount) == nil { problems.append("Enter the \(label.lowercased()).") }
            let full = initial ?? filamentWeight ?? newFilamentWeight
            if let value, let full, value > full {
                problems.append("\(label) is more than the spool holds (\(SpoolmanFormat.weight(full))).")
            }
            if startingAmount == .remaining { remaining = value } else { used = value }
            if remaining != nil, initial == nil, filamentWeight == nil, newFilamentWeight == nil {
                problems.append("Set the initial weight so Spoolman can work out what was used.")
            }
        }
        return SpoolCreate(
            filamentID: filamentID, price: price, initialWeight: initial, spoolWeight: tare,
            remainingWeight: remaining, usedWeight: used, location: FormNumber.text(location),
            lotNumber: FormNumber.text(lotNumber), comment: FormNumber.text(comment),
            extra: nil
        )
    }

    private var newFilamentWeight: Double? {
        guard case .new(let draft) = filament else { return nil }
        var ignored: [String] = []
        return FormNumber.optional(draft.weight, "", problems: &ignored)
    }
}

/// What adding a spool created, so the app can add the new vendor and filament to its catalog.
public struct SpoolCreation: Sendable {
    public var spool: Spool
    public var filament: Filament?
    public var vendor: Vendor?

    /// Creates the vendor, then the filament, then the spool, as needed. If a later step fails,
    /// the earlier ones stay in Spoolman (they are useful on their own) and the error says so.
    public static func run(_ draft: SpoolDraft, existingFilament: Filament? = nil,
                           client: SpoolmanClient) async throws -> SpoolCreation {
        let problems = draft.problems(filamentWeight: existingFilament?.weight)
        if let first = problems.first { throw DraftError.invalid(first) }
        switch draft.filament {
        case .existing(let id):
            let weight = existingFilament?.id == id ? existingFilament?.weight : nil
            let spool = try await client.createSpool(try draft.request(filamentID: id, filamentWeight: weight))
            return SpoolCreation(spool: spool)
        case .new(let filamentDraft):
            var vendor: Vendor?
            if case .new(let name) = filamentDraft.vendor {
                vendor = try await client.createVendor(VendorCreate(
                    name: name.trimmingCharacters(in: .whitespaces),
                    extra: try filamentDraft.vendorExtra.createValues()))
            }
            let filament = try await client.createFilament(try filamentDraft.request(vendorID: vendor?.id))
            do {
                let spool = try await client.createSpool(try draft.request(filamentID: filament.id,
                                                                           filamentWeight: filament.weight))
                return SpoolCreation(spool: spool, filament: filament, vendor: vendor ?? filament.vendor)
            } catch {
                throw PartialCreation(filament: filament, vendor: vendor, underlying: error)
            }
        case nil:
            throw DraftError.invalid("Choose a filament.")
        }
    }
}

/// The filament (and vendor) were created but the spool was not.
public struct PartialCreation: Error, @unchecked Sendable, LocalizedError {
    public var filament: Filament
    public var vendor: Vendor?
    public var underlying: Error

    public var errorDescription: String? {
        let reason = (underlying as? SpoolmanError)?.userMessage ?? underlying.localizedDescription
        return "Filament \"\(filament.displayName)\" was added, but the spool was not: \(reason)"
    }
}
