// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// What putting a spool on the scale will do, worked out the way Spoolman's
/// `PUT /spool/{id}/measure` does (`spoolman/database/spool.py`, `measure`, v0.27.1):
///
/// - Tare is the spool's empty weight, else the filament's, else the vendor's, else 0.
/// - Initial is the spool's net weight (0 counts as unset), else the filament's; none is an error.
/// - Heavier than full (initial + tare): the initial weight becomes reading − tare and used
///   resets to 0.
/// - Otherwise the difference since the last state is used. If that would go below the empty
///   spool, the rest of the spool is used instead.
///
/// Servers older than 0.17 have no `/measure`; `fallbackPatch` gives the same result as a PATCH.
public struct ReweighPlan: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Use this many grams (negative when the spool got heavier but not past full).
        case use(Double)
        /// Heavier than full: a new initial weight, used back to 0.
        case resetInitial(Double)
    }

    public var grossWeight: Double
    public var tare: Double
    public var tareIsKnown: Bool
    public var initialWeight: Double
    public var outcome: Outcome
    public var usedAfter: Double
    public var remainingAfter: Double

    /// The plan for a scale reading, or why the reading can't be used.
    public static func make(spool: Spool, grossWeight: Double) -> Result<ReweighPlan, DraftError> {
        guard grossWeight.isFinite, grossWeight >= 0 else {
            return .failure(.invalid("Enter what the scale reads, in grams."))
        }
        guard let initial = spool.effectiveInitialWeight else {
            return .failure(.invalid("Initial weight is not set. Edit the spool or its filament to add it."))
        }
        let knownTare = spool.effectiveSpoolWeight
        let tare = knownTare ?? 0
        let initialGross = initial + tare
        if grossWeight > initialGross {
            let newInitial = grossWeight - tare
            return .success(ReweighPlan(grossWeight: grossWeight, tare: tare, tareIsKnown: knownTare != nil,
                                        initialWeight: newInitial, outcome: .resetInitial(newInitial),
                                        usedAfter: 0, remainingAfter: newInitial))
        }
        let currentUse = initialGross - spool.usedWeight
        var weightToUse = currentUse - grossWeight
        // Spoolman's check, kept exactly as written upstream.
        if initialGross - weightToUse < tare {
            weightToUse = currentUse - tare
        }
        let used = max(0, spool.usedWeight + weightToUse)
        return .success(ReweighPlan(grossWeight: grossWeight, tare: tare, tareIsKnown: knownTare != nil,
                                    initialWeight: initial, outcome: .use(weightToUse),
                                    usedAfter: used, remainingAfter: max(0, initial - used)))
    }

    /// The change in used weight (positive = filament used).
    public var usedChange: Double {
        switch outcome {
        case .use(let grams): return grams
        case .resetInitial: return 0
        }
    }

    /// "Uses 42 g, leaves 758 g." and the like.
    public var summary: String {
        switch outcome {
        case .resetInitial(let initial):
            return "Heavier than a full spool: sets the initial weight to \(SpoolmanFormat.gramsWithUnit(initial)) and used to 0."
        case .use(let grams) where abs(grams) < 0.05:
            return "No change: \(SpoolmanFormat.weight(remainingAfter)) left."
        case .use(let grams) where grams < 0:
            return "Adds back \(SpoolmanFormat.gramsWithUnit(-grams)), leaves \(SpoolmanFormat.weight(remainingAfter))."
        case .use(let grams):
            return "Uses \(SpoolmanFormat.gramsWithUnit(grams)), leaves \(SpoolmanFormat.weight(remainingAfter))."
        }
    }

    /// For servers without `/measure` (before 0.17): the same result as a PATCH.
    public var fallbackPatch: SpoolPatch {
        var patch = SpoolPatch()
        switch outcome {
        case .resetInitial(let initial):
            patch.initialWeight = .set(initial)
            patch.usedWeight = .set(0)
        case .use:
            patch.usedWeight = .set(usedAfter)
        }
        return patch
    }

    public func notice(spoolID: Int) -> String {
        switch outcome {
        case .resetInitial: return "Reweighed #\(spoolID): new initial weight \(SpoolmanFormat.gramsWithUnit(initialWeight))."
        case .use: return "Reweighed #\(spoolID): \(SpoolmanFormat.weight(remainingAfter)) left."
        }
    }
}

extension SpoolmanClient {
    /// Reweighs with `/measure` when the server has it, else with the plan's PATCH.
    public func reweigh(_ spool: Spool, grossWeight: Double, features: ServerFeatures) async throws -> Spool {
        if features.hasMeasure {
            return try await measure(spool.id, grossWeight: grossWeight)
        }
        switch ReweighPlan.make(spool: spool, grossWeight: grossWeight) {
        case .success(let plan): return try await updateSpool(spool.id, plan.fallbackPatch)
        case .failure(let error): throw error
        }
    }
}
