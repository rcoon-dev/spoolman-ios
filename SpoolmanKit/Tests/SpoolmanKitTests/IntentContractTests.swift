// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

/// The Kit operations behind the Use Filament and Reweigh Spool intents, against a real Spoolman.
@Suite(.serialized, .enabled(if: Contract.enabled))
struct IntentContractTests {
    private func makeSpool(_ client: SpoolmanClient, used: Double = 0) async throws -> Spool {
        let filament = try await Contract.makeFilament(client, spoolWeight: 140)
        var create = SpoolCreate(filamentID: filament.id)
        create.usedWeight = used
        return try await client.createSpool(create)
    }

    @Test func useByIntentWeightAndLength() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)

        let byWeight = try await IntentSpoolActions.use(client: client, spoolID: spool.id, amount: 23, unit: .grams)
        #expect(abs(byWeight.after.usedWeight - 23) < 0.001)
        #expect(byWeight.dialog.hasPrefix("Used 23 g from spool \(spool.id), "))
        #expect(byWeight.dialog.hasSuffix("977 g left."))

        // 2 m of 1.75 mm PLA at 1.24 g/cm³ is about 5.97 g.
        let byLength = try await IntentSpoolActions.use(client: client, spoolID: spool.id, amount: 2, unit: .metres)
        let expected = FilamentMath.weight(fromLength: 2000, diameter: 1.75, density: 1.24)
        #expect(abs(byLength.after.usedWeight - (23 + expected)) < 0.01)
        #expect(byLength.dialog.hasPrefix("Used 2 m ("))

        let byMM = try await IntentSpoolActions.use(client: client, spoolID: spool.id, amount: 500, unit: .millimetres)
        let expectedMM = FilamentMath.weight(fromLength: 500, diameter: 1.75, density: 1.24)
        #expect(abs(byMM.after.usedWeight - (23 + expected + expectedMM)) < 0.01)

        await #expect(throws: IntentActionError.invalidAmount) {
            try await IntentSpoolActions.use(client: client, spoolID: spool.id, amount: 0, unit: .grams)
        }
        await #expect(throws: IntentActionError.spoolNotFound(999_999)) {
            try await IntentSpoolActions.use(client: client, spoolID: 999_999, amount: 5, unit: .grams)
        }
        try await client.deleteSpool(spool.id)
    }

    @Test func archivedSpoolIsRefused() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)
        _ = try await client.setArchived(spool.id, true)
        await #expect(throws: IntentActionError.archived(spool.id)) {
            try await IntentSpoolActions.use(client: client, spoolID: spool.id, amount: 5, unit: .grams)
        }
        await #expect(throws: IntentActionError.archived(spool.id)) {
            try await IntentSpoolActions.reweigh(client: client, spoolID: spool.id, grossWeight: 900,
                                                 features: ServerFeatures(version: "0.27.1"))
        }
        let unchanged = try await client.spool(spool.id)
        #expect(unchanged.usedWeight == spool.usedWeight)
        // Archived spools are still found by id in the picker, so the intent can explain.
        let all = try await client.spools(SpoolQuery(allowArchived: true)).items
        #expect(IntentSpoolSearch.matches("spool \(spool.id)", in: all).map(\.id) == [spool.id])
        #expect(!IntentSpoolSearch.suggestions(all).contains { $0.id == spool.id })
        try await client.deleteSpool(spool.id)
    }

    @Test func reweighByIntent() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)
        let features = ServerFeatures(version: try await client.info().version)
        // Full spool: 1000 g filament + 140 g tare. 940 g gross leaves 800 g.
        let result = try await IntentSpoolActions.reweigh(client: client, spoolID: spool.id, grossWeight: 940,
                                                         features: features)
        #expect(abs((result.after.remainingWeight ?? -1) - 800) < 0.01)
        #expect(result.dialog.hasPrefix("Reweighed spool \(spool.id), "))
        #expect(result.dialog.hasSuffix("800 g left."))

        // Servers before 0.17 use the PATCH fallback and land on the same weights.
        let legacy = try await IntentSpoolActions.reweigh(client: client, spoolID: spool.id, grossWeight: 840,
                                                         features: ServerFeatures(version: "0.16.0"))
        #expect(abs((legacy.after.remainingWeight ?? -1) - 700) < 0.01)

        // Above a full spool: refused, nothing changes.
        await #expect(throws: IntentActionError.wouldResetInitialWeight(spool.id)) {
            try await IntentSpoolActions.reweigh(client: client, spoolID: spool.id, grossWeight: 1300,
                                                 features: features)
        }
        let unchanged = try await client.spool(spool.id)
        #expect(unchanged.initialWeight == spool.initialWeight)
        #expect(abs((unchanged.remainingWeight ?? -1) - 700) < 0.01)

        await #expect(throws: IntentActionError.invalidGrossWeight) {
            try await IntentSpoolActions.reweigh(client: client, spoolID: spool.id, grossWeight: -1, features: features)
        }
        await #expect(throws: IntentActionError.spoolNotFound(999_999)) {
            try await IntentSpoolActions.reweigh(client: client, spoolID: 999_999, grossWeight: 900, features: features)
        }
        try await client.deleteSpool(spool.id)
    }

    @Test func unreachableServerIsANetworkError() async throws {
        let client = SpoolmanClient(address: try ServerAddress("http://127.0.0.1:9"))
        do {
            _ = try await IntentSpoolActions.use(client: client, spoolID: 1, amount: 5, unit: .grams)
            Issue.record("expected a network error")
        } catch let error as IntentActionError {
            guard case .server(let inner) = error, case .unreachable = inner else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(error.message.hasPrefix("Can't reach Spoolman."))
        }
    }
}
