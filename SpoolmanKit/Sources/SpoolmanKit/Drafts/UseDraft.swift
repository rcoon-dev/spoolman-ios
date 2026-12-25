// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// How a use is measured.
public enum UseUnit: String, CaseIterable, Identifiable, Sendable {
    case grams, metres, millimetres

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .grams: return "g"
        case .metres: return "m"
        case .millimetres: return "mm"
        }
    }
}

/// "Use filament": an amount by weight or length, or put some back. Sent as
/// `PUT /spool/{id}/use` with exactly one of `use_weight` (g) or `use_length` (mm).
public struct UseDraft: Equatable, Sendable {
    public var amount = ""
    public var unit: UseUnit = .grams
    /// Return filament to the spool (a failed print you unspooled, a correction).
    public var putBack = false

    public init(amount: String = "", unit: UseUnit = .grams, putBack: Bool = false) {
        self.amount = amount
        self.unit = unit
        self.putBack = putBack
    }

    /// Quick amounts for the chips, in the current unit.
    public var presets: [Double] {
        switch unit {
        case .grams: return [5, 10, 25, 50, 100]
        case .metres: return [1, 5, 10, 25, 50]
        case .millimetres: return [100, 500, 1000, 5000]
        }
    }

    /// The typed amount, positive, in the chosen unit.
    var value: Double? {
        SpoolmanFormat.parseNumber(amount).flatMap { $0 > 0 ? $0 : nil }
    }

    public var problem: String? {
        let trimmed = amount.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "Enter an amount." }
        guard let parsed = SpoolmanFormat.parseNumber(trimmed) else { return "That is not a number." }
        guard parsed > 0 else { return "Enter an amount above 0. Use Put back to return filament." }
        return nil
    }

    /// The request body, or nil while the amount is invalid.
    public var request: SpoolUse? {
        guard let value else { return nil }
        let sign: Double = putBack ? -1 : 1
        switch unit {
        case .grams: return .weight(sign * value)
        case .metres: return .length(sign * value * 1000)
        case .millimetres: return .length(sign * value)
        }
    }

    /// Grams this use takes off (negative when putting back), using the filament's density and
    /// diameter for lengths, as Spoolman does.
    public func grams(for filament: Filament) -> Double? {
        switch request {
        case .weight(let grams)?: return grams
        case .length(let mm)?:
            return FilamentMath.weight(fromLength: mm, diameter: filament.diameter, density: filament.density)
        case nil: return nil
        }
    }

    /// What the spool will look like after this use: Spoolman adds the grams to `used_weight`
    /// and floors it at 0.
    public func preview(for spool: Spool) -> UsePreview? {
        guard let grams = grams(for: spool.filament) else { return nil }
        let used = max(0, spool.usedWeight + grams)
        let remaining = spool.effectiveInitialWeight.map { $0 - used }
        return UsePreview(grams: grams, usedAfter: used, remainingAfter: remaining)
    }
}

public struct UsePreview: Equatable, Sendable {
    /// Grams taken off (negative when putting back).
    public var grams: Double
    public var usedAfter: Double
    /// Net filament left after, when the initial weight is known. Negative means the use is
    /// more than Spoolman thinks is left.
    public var remainingAfter: Double?

    public var overdraws: Bool { (remainingAfter ?? 0) < 0 }

    /// "Takes 12.5 g, leaves 787.5 g." or "Puts back 10 g, leaves 810 g."
    public var summary: String {
        let verb = grams < 0 ? "Puts back" : "Takes"
        var text = "\(verb) \(SpoolmanFormat.gramsWithUnit(abs(grams)))"
        if let remainingAfter {
            text += remainingAfter < 0
                ? ", more than is left (\(SpoolmanFormat.gramsWithUnit(-remainingAfter)) over)"
                : ", leaves \(SpoolmanFormat.weight(remainingAfter))"
        }
        return text + "."
    }

    /// The toast after the server confirms: "Used 12.5 g from #4."
    public static func notice(grams: Double, spoolID: Int) -> String {
        grams < 0
            ? "Put back \(SpoolmanFormat.gramsWithUnit(-grams)) on #\(spoolID)."
            : "Used \(SpoolmanFormat.gramsWithUnit(grams)) from #\(spoolID)."
    }
}
