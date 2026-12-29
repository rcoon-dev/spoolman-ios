// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

private enum CatalogContract {
    static func raw(_ client: SpoolmanClient, _ method: String, _ segments: [String],
                    json: String? = nil) async throws {
        var request = client.request(method, segments)
        if let json {
            request.httpBody = Data(json.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        _ = try await client.perform(request)
    }

    /// Defines an extra field and sets its value, as Spoolman's web client would.
    static func setExtra(_ client: SpoolmanClient, entity: String, id: Int, key: String) async throws {
        try await raw(client, "POST", ["field", entity, key],
                      json: #"{"name":"\#(key)","field_type":"text"}"#)
        try await raw(client, "PATCH", [entity, String(id)],
                      json: #"{"extra":{"\#(key)":"\"kept\""}}"#)
    }
}

extension ContractTests {
    @Test func catalogUpdatesFilamentAndPreservesOtherFields() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let key = "catalog_" + Contract.tag().lowercased()
        try await CatalogContract.setExtra(client, entity: "filament", id: filament.id, key: key)
        try await CatalogContract.raw(client, "PATCH", ["filament", String(filament.id)],
                                      json: #"{"external_id":"catalog-external"}"#)

        let initial = try await client.filament(filament.id)
        var draft = CatalogFilamentDraft(initial)
        draft.name = "Edited"
        draft.material = "PETG"
        draft.density = "1.27"
        draft.price = "24.5"
        draft.extruderTemp = "240"
        draft.colorMode = .multiple
        draft.multiColorHexes = "FF0000, 00FF00"
        draft.multiColorDirection = .longitudinal
        let updated = try await client.updateFilament(filament.id, try draft.patch())
        #expect(updated.name == "Edited")
        #expect(updated.material == "PETG")
        #expect(updated.density == 1.27)
        #expect(updated.price == 24.5)
        #expect(updated.settingsExtruderTemp == 240)
        #expect(updated.colorHex == nil)
        #expect(updated.multiColorHexes == "FF0000,00FF00")
        #expect(updated.multiColorDirection == .longitudinal)

        draft = CatalogFilamentDraft(updated)
        draft.vendorID = nil
        draft.price = ""
        draft.weight = ""
        draft.colorMode = .single
        draft.colorHex = "112233"
        let cleared = try await client.updateFilament(filament.id, try draft.patch())
        #expect(cleared.vendor == nil)
        #expect(cleared.price == nil)
        #expect(cleared.weight == nil)
        #expect(cleared.colorHex == "112233")
        #expect(cleared.multiColorHexes == nil)
        #expect(cleared.multiColorDirection == nil)
        #expect(cleared.extra[key] == #""kept""#)
        #expect(cleared.externalID == "catalog-external")
        #expect(cleared.diameter == initial.diameter)

        try await client.deleteCatalogItem(.filament(filament.id))
        if let vendor = filament.vendor { try await client.deleteCatalogItem(.vendor(vendor.id)) }
    }

    @Test func catalogUpdatesVendor() async throws {
        let client = try Contract.client()
        let tag = Contract.tag()
        let vendor = try await client.createVendor(VendorCreate(name: "Vendor \(tag)", comment: "Note",
                                                                emptySpoolWeight: 120))
        let key = "catalog_" + tag.lowercased()
        try await CatalogContract.setExtra(client, entity: "vendor", id: vendor.id, key: key)
        var draft = CatalogVendorDraft(try await client.vendor(vendor.id))
        draft.name = "Renamed \(tag)"
        draft.comment = ""
        draft.emptySpoolWeight = "135.5"
        let updated = try await client.updateVendor(vendor.id, try draft.patch())
        #expect(updated.name == "Renamed \(tag)")
        #expect(updated.comment == nil)
        #expect(updated.emptySpoolWeight == 135.5)
        #expect(updated.extra[key] == #""kept""#)

        draft = CatalogVendorDraft(updated)
        draft.emptySpoolWeight = ""
        let cleared = try await client.updateVendor(vendor.id, try draft.patch())
        #expect(cleared.emptySpoolWeight == nil)
        #expect(cleared.name == updated.name)
        try await client.deleteCatalogItem(.vendor(vendor.id))
    }

    @MainActor @Test func catalogCreatesLinkedFilament() async throws {
        let client = try Contract.client()
        let tag = Contract.tag()
        var draft = CatalogFilamentDraft()
        draft.name = "Created \(tag)"
        draft.createsVendor = true
        draft.newVendorName = "New \(tag)"
        draft.colorMode = .multiple
        draft.multiColorHexes = "FF0000,0000FF"
        draft.comment = "Comment"
        let created = try await CatalogSave.filament(draft, client: client)
        #expect(created.vendor?.name == "New \(tag)")
        #expect(created.multiColorHexes == "FF0000,0000FF")
        #expect(created.comment == "Comment")
        try await client.deleteCatalogItem(.filament(created.id))
        if let vendor = created.vendor { try await client.deleteCatalogItem(.vendor(vendor.id)) }
    }

    @Test func catalogDeletesUnusedFilamentAndVendor() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let vendor = try #require(filament.vendor)
        let usage = try await client.catalogUsage(.filament(filament.id))
        #expect(usage.count == 0)
        #expect(!usage.blocksDeletion)
        try await client.deleteCatalogItem(.filament(filament.id), confirmedUsage: usage)
        await #expect(throws: SpoolmanError.self) {
            _ = try await client.filament(filament.id)
        }

        let vendorUsage = try await client.catalogUsage(.vendor(vendor.id))
        #expect(vendorUsage.count == 0)
        try await client.deleteCatalogItem(.vendor(vendor.id), confirmedUsage: vendorUsage)
        await #expect(throws: SpoolmanError.self) {
            _ = try await client.vendor(vendor.id)
        }
    }

    @Test func catalogRefusesToDeleteFilamentUsedByActiveOrArchivedSpools() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let active = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        let archived = try await client.createSpool(SpoolCreate(filamentID: filament.id, archived: true))

        let usage = try await client.catalogUsage(.filament(filament.id))
        #expect(usage.count == 2)
        #expect(usage.archivedCount == 1)
        #expect(usage.blocksDeletion)

        // Check the raw server response and the same mapping the client uses.
        do {
            try await CatalogContract.raw(client, "DELETE", ["filament", String(filament.id)])
            Issue.record("Spoolman deleted a filament that is in use")
        } catch {
            #expect(error as? SpoolmanError
                    == .refused("Failed to delete filament, see server logs for more information."))
            let mapped = CatalogDeleteError.map(error, item: .filament(filament.id), usage: usage)
            #expect(mapped == .filamentInUse(usage))
        }

        try await client.deleteSpool(active.id)
        do {
            try await client.deleteCatalogItem(.filament(filament.id))
            Issue.record("Deleted a filament used by an archived spool")
        } catch let error as CatalogDeleteError {
            #expect(error.usage?.count == 1)
            #expect(error.usage?.archivedCount == 1)
        }
        #expect(try await client.filament(filament.id).id == filament.id)

        // Reassigning the remaining spool also frees the filament.
        let other = try await Contract.makeFilament(client)
        var move = SpoolPatch()
        move.filamentID = .set(other.id)
        _ = try await client.updateSpool(archived.id, move)
        try await client.deleteCatalogItem(.filament(filament.id))

        try await client.deleteSpool(archived.id)
        try await client.deleteCatalogItem(.filament(other.id))
        if let vendor = filament.vendor { try await client.deleteCatalogItem(.vendor(vendor.id)) }
        if let vendor = other.vendor { try await client.deleteCatalogItem(.vendor(vendor.id)) }
    }

    @Test func catalogDeletingVendorKeepsItsFilamentsAndSpools() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let vendor = try #require(filament.vendor)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))

        let usage = try await client.catalogUsage(.vendor(vendor.id))
        #expect(usage.count == 1)
        #expect(usage.filaments.map(\.id) == [filament.id])
        #expect(!usage.blocksDeletion)
        #expect(usage.confirmationMessage.contains("with no vendor"))

        try await client.deleteCatalogItem(.vendor(vendor.id), confirmedUsage: usage)
        #expect(try await client.filament(filament.id).vendor == nil)
        let remaining = try await client.spool(spool.id)
        #expect(remaining.filament.id == filament.id)
        #expect(remaining.filament.vendor == nil)

        try await client.deleteSpool(spool.id)
        try await client.deleteCatalogItem(.filament(filament.id))
    }
}
