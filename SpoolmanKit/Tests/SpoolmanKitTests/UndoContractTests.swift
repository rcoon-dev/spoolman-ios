// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite(.serialized, .enabled(if: Contract.enabled)) @MainActor
struct UndoContractTests {
    private func makeSpool(_ client: SpoolmanClient) async throws -> Spool {
        let filament = try await Contract.makeFilament(client, spoolWeight: 140)
        var create = SpoolCreate(filamentID: filament.id)
        create.usedWeight = 100
        return try await client.createSpool(create)
    }

    @Test func useThenUndoRestoresUsedWeight() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)
        let controller = SpoolUndoController(client: client, automaticExpiration: false)
        let requests: [SpoolUse] = [.weight(12.5), .length(1500), .weight(-20), .length(-500), .weight(-5000)]
        for request in requests {
            let expected = try await client.spool(spool.id)
            let updated = try await controller.use(spool, request, message: "Used.")
            #expect(updated.usedWeight != expected.usedWeight)
            let item = try #require(controller.pending)
            let undone = await controller.undo(item.id)
            #expect(undone)
            let restored = try await client.spool(spool.id)
            let difference: Double = restored.usedWeight - expected.usedWeight
            #expect(abs(difference) < 0.0001)
            #expect(restored.initialWeight == expected.initialWeight)
            #expect(controller.failure == nil)
        }
        try await client.deleteSpool(spool.id)
    }

    @Test func reweighThenUndoRestoresUsedWeight() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)
        let controller = SpoolUndoController(client: client, automaticExpiration: false)
        // A normal reading, an empty reading, and the fallback for servers before 0.17.
        let readings: [Double] = [900, 20, 1100]
        for reading in readings {
            let updated = try await controller.reweigh(spool, grossWeight: reading,
                                                       features: ServerFeatures(version: "0.27.1"),
                                                       message: "Reweighed.")
            #expect(updated.usedWeight != spool.usedWeight)
            let item = try #require(controller.pending)
            #expect(await controller.undo(item.id))
            let restored = try await client.spool(spool.id)
            #expect(restored.usedWeight == spool.usedWeight)
            #expect(restored.initialWeight == spool.initialWeight)
        }
        let legacy = ServerFeatures(version: "0.16.0")
        _ = try await controller.reweigh(spool, grossWeight: 900, features: legacy, message: "Reweighed.")
        let item = try #require(controller.pending)
        #expect(await controller.undo(item.id))
        let restored = try await client.spool(spool.id)
        #expect(restored.usedWeight == spool.usedWeight)
        try await client.deleteSpool(spool.id)
    }

    @Test func resetReweighThenUndoRestoresBothWeights() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)
        let controller = SpoolUndoController(client: client, automaticExpiration: false)

        let updated = try await controller.reweigh(spool, grossWeight: 1340,
                                                   features: ServerFeatures(version: "0.27.1"),
                                                   message: "Reweighed.")
        #expect(updated.initialWeight == 1200)
        #expect(updated.usedWeight == 0)
        let item = try #require(controller.pending)
        #expect(await controller.undo(item.id))
        let restored = try await client.spool(spool.id)
        #expect(restored.initialWeight == spool.initialWeight)
        #expect(restored.usedWeight == spool.usedWeight)
        #expect(restored.remainingWeight == spool.remainingWeight)

        // A spool that inherits its initial weight goes back to having none of its own.
        var clear = SpoolPatch()
        clear.initialWeight = .clear
        let inherited = try await client.updateSpool(spool.id, clear)
        #expect(inherited.initialWeight == nil)
        let reset = try await controller.reweigh(inherited, grossWeight: 1340,
                                                 features: ServerFeatures(version: "0.27.1"),
                                                 message: "Reweighed.")
        #expect(reset.initialWeight == 1200)
        let inheritedItem = try #require(controller.pending)
        #expect(await controller.undo(inheritedItem.id))
        let inheritedRestored = try await client.spool(spool.id)
        #expect(inheritedRestored.initialWeight == nil)
        #expect(inheritedRestored.usedWeight == inherited.usedWeight)
        try await client.deleteSpool(spool.id)
    }

    @Test func undoRefusesToOverwriteALaterServerChange() async throws {
        let client = try Contract.client()
        let spool = try await makeSpool(client)
        let controller = SpoolUndoController(client: client, automaticExpiration: false)
        _ = try await controller.reweigh(spool, grossWeight: 900,
                                         features: ServerFeatures(version: "0.27.1"), message: "Reweighed.")
        let item = try #require(controller.pending)
        let later = try await client.use(spool.id, .weight(10))
        #expect(await controller.undo(item.id) == false)
        let current = try await client.spool(spool.id)
        #expect(current.usedWeight == later.usedWeight)
        #expect(controller.pending == nil)
        #expect(controller.failure != nil)
        try await client.deleteSpool(spool.id)
    }
}
