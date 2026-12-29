// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

private func filament(_ id: Int = 1, name: String? = "Galaxy Black", vendor: String? = "ELEGOO",
                      material: String? = "PLA") -> Filament {
    Filament(id: id, registered: Date(timeIntervalSince1970: 0), name: name,
             vendor: vendor.map { Vendor(id: 1, registered: Date(timeIntervalSince1970: 0), name: $0) },
             material: material, density: 1.24, diameter: 1.75, extra: [:])
}

private func spool(_ id: Int, filament: Filament = filament(), location: String? = nil,
                   remaining: Double? = 677, archived: Bool = false, lastUsed: Date? = nil) -> Spool {
    Spool(id: id, lastUsed: lastUsed, filament: filament, remainingWeight: remaining,
          initialWeight: 1000, location: location, archived: archived)
}

@Suite struct IntentSpoolSearchTests {
    @Test func readsIDs() {
        #expect(IntentSpoolSearch.spoolID(in: "12") == 12)
        #expect(IntentSpoolSearch.spoolID(in: "#12") == 12)
        #expect(IntentSpoolSearch.spoolID(in: "spool 12") == 12)
        #expect(IntentSpoolSearch.spoolID(in: "Spool #12") == 12)
        #expect(IntentSpoolSearch.spoolID(in: "  number 7 ") == 7)
        #expect(IntentSpoolSearch.spoolID(in: "nougat") == nil)
        #expect(IntentSpoolSearch.spoolID(in: "PLA 12") == nil)
        #expect(IntentSpoolSearch.spoolID(in: "0") == nil)
        #expect(IntentSpoolSearch.spoolID(in: "") == nil)
    }

    @Test func matchesByIDExactly() {
        let spools = [spool(1), spool(12), spool(120), spool(5, archived: true)]
        #expect(IntentSpoolSearch.matches("spool 12", in: spools).map(\.id) == [12])
        #expect(IntentSpoolSearch.matches("#5", in: spools).map(\.id) == [5])
        #expect(IntentSpoolSearch.matches("99", in: spools).isEmpty)
    }

    @Test func matchesByNameWithActiveFirst() {
        let spools = [
            spool(1, filament: filament(1, name: "Galaxy Black")),
            spool(2, filament: filament(2, name: "Galaxy Black"), archived: true),
            spool(3, filament: filament(3, name: "Red", vendor: "Prusament")),
            spool(4, filament: filament(4, name: "Galaxy White")),
        ]
        #expect(IntentSpoolSearch.matches("galaxy black", in: spools).map(\.id) == [1, 2])
        #expect(IntentSpoolSearch.matches("prusament", in: spools).map(\.id) == [3])
        #expect(IntentSpoolSearch.matches("galaxy", in: spools).map(\.id) == [4, 1, 2])
    }

    @Test func suggestionsSkipArchivedAndPreferRecentlyUsed() {
        let old = Date(timeIntervalSince1970: 100)
        let recent = Date(timeIntervalSince1970: 200)
        let spools = [spool(1, lastUsed: old), spool(2), spool(3, archived: true, lastUsed: recent),
                      spool(4, lastUsed: recent)]
        #expect(IntentSpoolSearch.suggestions(spools).map(\.id) == [4, 1, 2])
        #expect(IntentSpoolSearch.suggestions(spools, limit: 2).map(\.id) == [4, 1])
        #expect(IntentSpoolSearch.matches("  ", in: spools).map(\.id) == [4, 1, 2])
    }

    @Test func keepsIdentifierOrder() {
        let spools = [spool(1), spool(2), spool(3)]
        #expect(IntentSpoolSearch.ordered(spools, byIDs: [3, 9, 1]).map(\.id) == [3, 1])
    }

    @Test func entityText() {
        let entity = IntentSpool(spool(12, location: "Shelf A"))
        #expect(entity.title == "#12 ELEGOO - Galaxy Black")
        #expect(entity.subtitle == "PLA · 677 g left · Shelf A")
        #expect(entity.spokenName == "spool 12, ELEGOO - Galaxy Black")
        #expect(IntentSpool(spool(3, remaining: nil, archived: true)).subtitle == "PLA · (archived)")
    }
}

@Suite struct IntentDialogTests {
    @Test func useDialogs() {
        let before = spool(12, remaining: 700)
        var after = before
        after.usedWeight = 23
        after.remainingWeight = 677
        #expect(IntentSpoolActions.useDialog(amount: 23, unit: .grams, before: before, after: after)
            == "Used 23 g from spool 12, ELEGOO - Galaxy Black. 677 g left.")
        var lengthAfter = before
        lengthAfter.usedWeight = 5.95
        lengthAfter.remainingWeight = 694.05
        #expect(IntentSpoolActions.useDialog(amount: 2, unit: .metres, before: before, after: lengthAfter)
            == "Used 2 m (6 g) from spool 12, ELEGOO - Galaxy Black. 694.1 g left.")
        #expect(IntentSpoolActions.useDialog(amount: 500, unit: .millimetres, before: before, after: lengthAfter)
            == "Used 500 mm (6 g) from spool 12, ELEGOO - Galaxy Black. 694.1 g left.")
        var unknown = after
        unknown.remainingWeight = nil
        #expect(IntentSpoolActions.useDialog(amount: 23, unit: .grams, before: before, after: unknown)
            == "Used 23 g from spool 12, ELEGOO - Galaxy Black.")
    }

    @Test func reweighDialog() {
        var after = spool(12)
        after.remainingWeight = 677
        #expect(IntentSpoolActions.reweighDialog(grossWeight: 817, after: after)
            == "Reweighed spool 12, ELEGOO - Galaxy Black: 817 g on the scale. 677 g left.")
    }

    @Test func errorMessages() {
        #expect(IntentActionError.spoolNotFound(12).message == "Spool 12 was not found on the selected server.")
        #expect(IntentActionError.archived(4).message.hasPrefix("Spool 4 is archived."))
        #expect(IntentActionError.noServer.message.contains("No Spoolman server"))
        #expect(IntentActionError.server(.unreachable("Offline.")).message == "Can't reach Spoolman. Offline.")
    }
}

@Suite(.serialized) @MainActor struct IntentServerSelectionTests {
    @Test func selectedServerAndMissingServer() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ServerRegistry(fileURL: dir.appendingPathComponent("servers.json"),
                                      secrets: InMemorySecretStore())
        #expect(throws: IntentActionError.noServer) { try registry.selectedClient() }
        let a = SavedServer(name: "A", address: try ServerAddress("http://a.example:7912"))
        let b = SavedServer(name: "B", address: try ServerAddress("http://b.example:7912/spoolman"))
        try registry.add(a, secret: nil)
        try registry.add(b, secret: nil)
        try registry.select(a.id)
        #expect(try registry.selectedClient().server.id == a.id)
        try registry.select(b.id)
        let reloaded = ServerRegistry(fileURL: dir.appendingPathComponent("servers.json"),
                                      secrets: InMemorySecretStore())
        #expect(try reloaded.selectedClient().server.id == b.id)
    }
}
