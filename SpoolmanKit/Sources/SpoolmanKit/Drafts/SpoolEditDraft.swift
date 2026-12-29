// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// The edit-spool form, starting from the server's copy. `patch()` sends only what changed,
/// and a field emptied by the user is cleared (sent as `null`).
public struct SpoolEditDraft: Equatable, Sendable {
    public let original: Spool
    public var priceContext = PriceInputContext()
    public var filamentID: Int
    public var initialWeight: String
    public var spoolWeight: String
    public var usedWeight: String
    public var price: String
    public var location: String
    public var lotNumber: String
    public var comment: String
    /// The spool's extra fields.
    public var extra: ExtraFieldsDraft

    public init(_ spool: Spool, extraFields: [ExtraField] = []) {
        extra = ExtraFieldsDraft(fields: extraFields, values: spool.extra, mode: .edit)
        original = spool
        filamentID = spool.filament.id
        initialWeight = FormNumber.field(spool.initialWeight)
        spoolWeight = FormNumber.field(spool.spoolWeight)
        usedWeight = FormNumber.field(spool.usedWeight)
        price = CurrencyFormatter(currency: nil).input(spool.price)
        location = spool.location ?? ""
        lotNumber = spool.lotNumber ?? ""
        comment = spool.comment ?? ""
    }

    public var problems: [String] {
        var problems: [String] = []
        _ = build(&problems)
        return problems + extra.problems
    }

    public var hasChanges: Bool {
        var ignored: [String] = []
        return !build(&ignored).isEmpty || extra.hasChanges
    }

    public func patch() throws -> SpoolPatch {
        var problems: [String] = []
        var patch = build(&problems)
        problems += extra.problems
        if let first = problems.first { throw DraftError.invalid(first) }
        if let changes = try extra.changes() { patch.extra = .set(changes) }
        return patch
    }

    private func build(_ problems: inout [String]) -> SpoolPatch {
        var patch = SpoolPatch()
        if filamentID != original.filament.id { patch.filamentID = .set(filamentID) }
        let initial = FormNumber.optional(initialWeight, "Initial weight", problems: &problems)
        patch.initialWeight = Self.diff(original.initialWeight, initial, text: initialWeight)
        let tare = FormNumber.optional(spoolWeight, "Empty spool weight", problems: &problems)
        patch.spoolWeight = Self.diff(original.spoolWeight, tare, text: spoolWeight)
        let used = FormNumber.optional(usedWeight, "Used weight", problems: &problems)
        if used == nil, FormNumber.text(usedWeight) == nil {
            problems.append("Enter the used weight (0 for none).")
        } else if let used, abs(used - original.usedWeight) > 0.0005 {
            patch.usedWeight = .set(used)
        }
        if let used, let full = initial ?? (initialWeight.isEmpty ? nil : original.initialWeight)
            ?? original.filament.weight, used > full {
            problems.append("Used weight is more than the spool holds (\(SpoolmanFormat.weight(full))).")
        }
        if original.price != nil, self.price == priceContext.formatter.input(original.price) {
            patch.price = .unchanged
        } else {
            let price = priceContext.read(self.price, problems: &problems)
            patch.price = Self.diff(original.price, price, text: self.price)
        }
        patch.location = Self.diff(original.location, FormNumber.text(location))
        patch.lotNumber = Self.diff(original.lotNumber, FormNumber.text(lotNumber))
        patch.comment = Self.diff(original.comment, FormNumber.text(comment))
        return patch
    }

    /// Unchanged when equal (or when the text did not parse); clear when emptied.
    static func diff(_ old: Double?, _ new: Double?, text: String) -> PatchField<Double> {
        let blank = FormNumber.text(text) == nil
        if new == nil && !blank { return .unchanged }  // a parse problem; reported elsewhere
        switch (old, new) {
        case (nil, nil): return .unchanged
        case let (old?, new?) where abs(old - new) < 0.0005: return .unchanged
        case (_, nil): return .clear
        case (_, let new?): return .set(new)
        }
    }

    static func diff(_ old: String?, _ new: String?) -> PatchField<String> {
        let old = old.flatMap(FormNumber.text)
        if old == new { return .unchanged }
        return new.map { .set($0) } ?? .clear
    }
}
