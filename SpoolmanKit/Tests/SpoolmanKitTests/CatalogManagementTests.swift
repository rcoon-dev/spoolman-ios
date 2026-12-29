// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

private final class CatalogStub: @unchecked Sendable {
    private let lock = NSLock()
    private var deleteReply: StubServer.Reply = .json(200, #"{"message":"Success!"}"#)
    private var spools: [Spool] = []
    private var filaments: [Filament] = []
    private var failUsage = false
    private var appearOnDelete = false
    private var includeCount = true

    func setSpools(_ value: [Spool]) { locked { spools = value } }
    func setFilaments(_ value: [Filament]) { locked { filaments = value } }
    func setDeleteReply(_ value: StubServer.Reply) { locked { deleteReply = value } }
    func setFailUsage(_ value: Bool) { locked { failUsage = value } }
    func setAppearOnDelete(_ value: Bool) { locked { appearOnDelete = value } }
    func setIncludeCount(_ value: Bool) { locked { includeCount = value } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func reply(_ request: StubServer.Seen) -> StubServer.Reply {
        locked {
            let components = URLComponents(string: request.target)
            let path = components?.path ?? request.target
            let query = components?.queryItems ?? []
            let encoder = JSONEncoder()

            if request.method == "DELETE" {
                if appearOnDelete {
                    spools = [CatalogData.spool(1)]
                }
                return deleteReply
            }
            if path == "/api/v1/spool" {
                if failUsage { return .fail(.notConnectedToInternet) }
                let archived = query.contains { $0.name == "allow_archived" && $0.value == "true" }
                var result = archived ? spools : spools.filter { !$0.archived }
                let total = result.count
                if let limit = query.first(where: { $0.name == "limit" })?.value, let n = Int(limit) {
                    result = Array(result.prefix(n))
                }
                let data = (try? encoder.encode(result)) ?? Data()
                if !includeCount { return .data(200, data) }
                return .jsonHeaders(200, String(decoding: data, as: UTF8.self), ["X-Total-Count": String(total)])
            }
            if path == "/api/v1/filament" {
                return .data(200, (try? encoder.encode(filaments)) ?? Data())
            }
            if path == "/api/v1/filament/1" {
                if request.method == "PATCH" {
                    return .data(200, (try? encoder.encode(CatalogData.filament())) ?? Data())
                }
                return .data(200, (try? encoder.encode(CatalogData.filament())) ?? Data())
            }
            if path == "/api/v1/vendor/1" {
                return .data(200, (try? encoder.encode(CatalogData.vendor())) ?? Data())
            }
            if path == "/api/v1/vendor" && request.method == "GET" {
                return .data(200, (try? encoder.encode([CatalogData.vendor()])) ?? Data())
            }
            return .json(404, #"{"message":"Not found."}"#)
        }
    }
}

private enum CatalogData {
    static func vendor(_ id: Int = 1, name: String = "Acme") -> Vendor {
        Vendor(id: id, name: name, comment: "Maker", emptySpoolWeight: 180, extra: ["site": #""web""#])
    }

    static func filament(_ id: Int = 1, name: String? = "Black", vendor: Vendor? = CatalogData.vendor(),
                         material: String? = "PLA", price: Double? = 20) -> Filament {
        Filament(id: id, name: name, vendor: vendor, material: material, price: price,
                 density: 1.23456, diameter: 1.75, weight: 1000, spoolWeight: 180,
                 articleNumber: "A-100", comment: "Matte", settingsExtruderTemp: 210,
                 settingsBedTemp: 60, colorHex: "112233", externalID: "external",
                 extra: ["finish": #""matte""#])
    }

    static func spool(_ id: Int, archived: Bool = false) -> Spool {
        Spool(id: id, filament: filament(), archived: archived)
    }

    static func server(_ state: CatalogStub) -> StubServer {
        StubServer { request in state.reply(request) }
    }
}

private func canonical(_ patch: CatalogPatch) throws -> NSDictionary {
    try NSDictionary(dictionary: Fixture.object(patch))
}

@Suite struct CatalogManagementTests {
    @Test func filamentSearchFiltersAndSorting() {
        let a = CatalogData.filament(1, name: "Zebra", vendor: CatalogData.vendor(1, name: "Bravo"),
                                     material: "PLA", price: 30)
        let b = CatalogData.filament(2, name: "Alpha", vendor: CatalogData.vendor(2, name: "Acme"),
                                     material: "PETG", price: nil)
        let c = CatalogData.filament(3, name: "Café", vendor: nil, material: nil, price: 10)
        let all = [a, b, c]
        var filter = CatalogFilamentFilter()
        #expect(filter.apply(all).map(\.id) == [2, 3, 1])

        filter.search = "cafe"
        #expect(filter.apply(all).map(\.id) == [3])
        filter.search = "bravo pla"
        #expect(filter.apply(all).map(\.id) == [1])
        filter.search = "#112233 A-100"
        #expect(filter.apply(all).count == 3)

        filter.clear()
        filter.material = "petg"
        #expect(filter.apply(all).map(\.id) == [2])
        filter.clear()
        filter.vendorID = -1
        #expect(filter.apply(all).map(\.id) == [3])
        filter.vendorID = 1
        #expect(filter.apply(all).map(\.id) == [1])

        filter.clear()
        filter.sort = .vendor
        #expect(filter.apply(all).map(\.id) == [2, 1, 3])
        filter.sort = .material
        #expect(filter.apply(all).map(\.id) == [2, 1, 3])
        filter.sort = .newest
        #expect(filter.apply(all).map(\.id) == [3, 2, 1])
        filter.sort = .price
        #expect(filter.apply(all).map(\.id) == [3, 1, 2])
        #expect(!filter.isFiltering)

        filter.vendorID = 2
        filter.material = "PETG"
        filter.reconcile(filaments: [a], vendors: [CatalogData.vendor(1, name: "Bravo")])
        #expect(!filter.isFiltering)
        #expect(CatalogFilamentFilter.materials(all) == ["PETG", "PLA"])
    }

    @Test func vendorSearchAndSorting() {
        let a = Vendor(id: 1, name: "Zulu", comment: "Local shop")
        let b = Vendor(id: 2, name: "Alpha")
        let c = Vendor(id: 3, name: "Middle")
        let filaments = [
            CatalogData.filament(1, name: "Silk", vendor: a, material: "TPU"),
            CatalogData.filament(2, name: "Matte", vendor: a, material: "PLA"),
            CatalogData.filament(3, name: "Clear", vendor: c, material: "PETG"),
        ]
        var filter = CatalogVendorFilter()
        #expect(filter.apply([a, b, c], filaments: filaments).map(\.id) == [2, 3, 1])
        filter.sort = .newest
        #expect(filter.apply([a, b, c], filaments: filaments).map(\.id) == [3, 2, 1])
        filter.sort = .mostFilaments
        #expect(filter.apply([a, b, c], filaments: filaments).map(\.id) == [1, 3, 2])
        filter.search = "local"
        #expect(filter.apply([a, b, c], filaments: filaments).map(\.id) == [1])
        filter.search = "TPU"
        #expect(filter.apply([a, b, c], filaments: filaments).map(\.id) == [1])
        #expect(CatalogVendorFilter.filamentCounts(filaments) == [1: 2, 3: 1])
    }

    @Test func filamentEditsSendOnlyChangesAndClearEmptiedFields() throws {
        var draft = CatalogFilamentDraft(CatalogData.filament())
        #expect(!draft.hasChanges)
        #expect(try draft.patch().isEmpty)
        #expect(draft.density == "1.23456")

        draft.name = "White"
        draft.price = "21,5"
        draft.comment = "  "
        draft.vendorID = nil
        draft.extruderTemp = ""
        let body = try Fixture.object(draft.patch())
        #expect(Set(body.keys) == Set(["name", "price", "comment", "vendor_id", "settings_extruder_temp"]))
        #expect(body["name"] as? String == "White")
        #expect(body["price"] as? Double == 21.5)
        #expect(body["comment"] is NSNull)
        #expect(body["vendor_id"] is NSNull)
        #expect(body["settings_extruder_temp"] is NSNull)
    }

    @Test func colourChangesAreSentTogether() throws {
        var draft = CatalogFilamentDraft(CatalogData.filament())
        draft.colorMode = .multiple
        draft.multiColorHexes = "#ff0000, 00ff00"
        var body = try Fixture.object(draft.patch())
        #expect(body["color_hex"] is NSNull)
        #expect(body["multi_color_hexes"] as? String == "FF0000,00FF00")
        #expect(body["multi_color_direction"] as? String == "coaxial")

        var multi = CatalogData.filament()
        multi.colorHex = nil
        multi.multiColorHexes = "FF0000,00FF00"
        multi.multiColorDirection = .coaxial
        draft = CatalogFilamentDraft(multi)
        draft.multiColorDirection = .longitudinal
        body = try Fixture.object(draft.patch())
        #expect(body["multi_color_hexes"] as? String == "FF0000,00FF00")
        #expect(body["multi_color_direction"] as? String == "longitudinal")

        draft = CatalogFilamentDraft(multi)
        draft.colorMode = .single
        draft.colorHex = ""
        body = try Fixture.object(draft.patch())
        #expect(body["color_hex"] is NSNull)
        #expect(body["multi_color_hexes"] is NSNull)
        #expect(body["multi_color_direction"] is NSNull)
    }

    @Test func filamentValidation() throws {
        var draft = CatalogFilamentDraft()
        #expect(!draft.problems.isEmpty)
        draft.name = "Test"
        draft.material = "PLA"
        draft.applyMaterialDefaults(previous: "")
        #expect(draft.density == "1.24")
        #expect(draft.problems.isEmpty)
        let request = try draft.request()
        #expect(request.density == 1.24)
        #expect(request.diameter == 1.75)

        var edit = CatalogFilamentDraft(CatalogData.filament())
        edit.density = ""
        edit.diameter = "0"
        edit.weight = "0"
        edit.spoolWeight = "-1"
        edit.bedTemp = "20.5"
        edit.colorHex = "XYZ"
        edit.name = String(repeating: "a", count: 65)
        edit.comment = String(repeating: "a", count: 1025)
        #expect(edit.problems.count == 8)
        #expect(throws: DraftError.self) { try edit.patch() }

        edit = CatalogFilamentDraft(CatalogData.filament())
        edit.name = ""
        edit.material = ""
        #expect(!edit.problems.isEmpty)
        edit.colorMode = .multiple
        edit.multiColorHexes = "FF0000"
        #expect(edit.problems.count == 2)

        // Editing an existing filament doesn't replace its values when the material changes.
        edit = CatalogFilamentDraft(CatalogData.filament())
        edit.material = "PETG"
        edit.applyMaterialDefaults(previous: "PLA")
        #expect(edit.density == "1.23456")
    }

    @Test func vendorDrafts() throws {
        var draft = CatalogVendorDraft()
        #expect(draft.problems == ["Enter the vendor's name."])
        draft.name = " New "
        draft.emptySpoolWeight = "150"
        let created = try draft.request()
        #expect(created == VendorCreate(name: "New", emptySpoolWeight: 150))

        var edit = CatalogVendorDraft(CatalogData.vendor())
        #expect(!edit.hasChanges)
        edit.emptySpoolWeight = ""
        edit.comment = ""
        let body = try Fixture.object(edit.patch())
        #expect(Set(body.keys) == Set(["empty_spool_weight", "comment"]))
        #expect(body["empty_spool_weight"] is NSNull)
        #expect(body["comment"] is NSNull)

        edit.name = ""
        edit.emptySpoolWeight = "-2"
        #expect(edit.problems.count == 2)
    }

    @Test func usageIncludesArchivedSpools() async throws {
        let state = CatalogStub()
        var spools: [Spool] = []
        for id in 1...25 { spools.append(CatalogData.spool(id, archived: id > 20)) }
        state.setSpools(spools)
        let server = CatalogData.server(state)
        let usage = try await server.client().catalogUsage(.filament(1))
        #expect(usage.count == 25)
        #expect(usage.archivedCount == 5)
        #expect(usage.spools.count == 20)
        #expect(usage.blocksDeletion)
        #expect(usage.blockedMessage.contains("25 spools"))
        #expect(server.requests.contains { $0.target.contains("allow_archived=true") })

        state.setIncludeCount(false)
        let withoutHeader = try await server.client().catalogUsage(.filament(1))
        #expect(withoutHeader.count == 25)
        #expect(withoutHeader.archivedCount == 5)

        state.setSpools([CatalogData.spool(1, archived: true)])
        let one = try await server.client().catalogUsage(.filament(1))
        #expect(one.count == 1)
        #expect(one.blockedMessage.hasPrefix("This filament is used by 1 spool"))
    }

    @Test func inUseFilamentIsNotDeleted() async throws {
        let state = CatalogStub()
        state.setSpools([CatalogData.spool(1, archived: true)])
        let server = CatalogData.server(state)
        do {
            try await server.client().deleteCatalogItem(.filament(1))
            Issue.record("Deleted a filament that is in use")
        } catch let error as CatalogDeleteError {
            #expect(error.usage?.count == 1)
        }
        #expect(!server.requests.contains { $0.method == "DELETE" })
    }

    @Test func serverRefusalAfterPrecheckIsMapped() async throws {
        let state = CatalogStub()
        state.setAppearOnDelete(true)
        state.setDeleteReply(.json(403, #"{"message":"Failed to delete filament, see server logs for more information."}"#))
        let server = CatalogData.server(state)
        do {
            try await server.client().deleteCatalogItem(.filament(1))
            Issue.record("Expected a refusal")
        } catch let error as CatalogDeleteError {
            #expect(error.usage?.count == 1)
            #expect(error.message.contains("1 spool"))
        }

        state.setAppearOnDelete(false)
        state.setSpools([])
        state.setDeleteReply(.typed(403, "text/html", "<html>Forbidden</html>"))
        await #expect(throws: CatalogDeleteError.other(.needsCredentials)) {
            try await server.client().deleteCatalogItem(.filament(1))
        }

        #expect(CatalogDeleteError.map(SpoolmanError.refused("no"), item: .filament(1), usage: nil)
                == .filamentRefused)
        let vendorUsage = CatalogUsage(item: .vendor(1), count: 2)
        #expect(CatalogDeleteError.map(SpoolmanError.refused("no"), item: .vendor(1), usage: vendorUsage)
                == .vendorRefused(2))
        #expect(CatalogDeleteError.map(SpoolmanError.unreachable("Offline"), item: .filament(1), usage: nil)
                == .other(.unreachable("Offline")))
    }

    @Test func vendorDeletionNeedsTheConfirmedFilaments() async throws {
        let state = CatalogStub()
        state.setFilaments([CatalogData.filament(1)])
        let server = CatalogData.server(state)
        let confirmed = try await server.client().catalogUsage(.vendor(1))
        #expect(!confirmed.blocksDeletion)
        #expect(confirmed.confirmationMessage.contains("1 filament uses this vendor"))

        state.setFilaments([CatalogData.filament(1), CatalogData.filament(2)])
        do {
            try await server.client().deleteCatalogItem(.vendor(1), confirmedUsage: confirmed)
            Issue.record("Deleted without confirming the new filament")
        } catch let error as CatalogDeleteError {
            #expect(error.usage?.count == 2)
        }
        #expect(!server.requests.contains { $0.method == "DELETE" })

        let fresh = try await server.client().catalogUsage(.vendor(1))
        try await server.client().deleteCatalogItem(.vendor(1), confirmedUsage: fresh)
        #expect(server.requests.filter { $0.method == "DELETE" }.map(\.target) == ["/api/v1/vendor/1"])
    }

    @Test func failedUsageCheckPreventsDeletion() async throws {
        let state = CatalogStub()
        state.setFailUsage(true)
        let server = CatalogData.server(state)
        await #expect(throws: CatalogDeleteError.self) {
            try await server.client().deleteCatalogItem(.filament(1))
        }
        #expect(!server.requests.contains { $0.method == "DELETE" })
    }

    @MainActor @Test func detailModelConfirmsAndDeletes() async throws {
        let state = CatalogStub()
        state.setSpools([CatalogData.spool(1)])
        let server = CatalogData.server(state)
        let client = server.client()
        let model = CatalogDetailModel(item: .filament(1))
        await model.load(client: client)
        #expect(model.filament?.name == "Black")
        await model.prepareDelete(client: client)
        #expect(model.confirmation == nil)
        #expect(model.error?.contains("1 spool") == true)

        state.setSpools([])
        await model.prepareDelete(client: client)
        let confirmation = try #require(model.confirmation)
        #expect(!server.requests.contains { $0.method == "DELETE" })
        let deleted = await model.confirmDelete(client: client, confirmed: confirmation)
        #expect(deleted)
        #expect(model.missing)
    }

    @MainActor @Test func savingCreatesVendorOnceAndKeepsItAfterFailure() async throws {
        let vendorData = try JSONEncoder().encode(CatalogData.vendor())
        let server = StubServer { request in
            if request.method == "POST" && request.target == "/api/v1/vendor" {
                return .data(200, vendorData)
            }
            if request.method == "POST" && request.target == "/api/v1/filament" {
                return .json(400, #"{"message":"Try later."}"#)
            }
            return .json(404, #"{"message":"Not found."}"#)
        }
        var draft = CatalogFilamentDraft()
        draft.name = "New"
        draft.createsVendor = true
        draft.newVendorName = "Acme"
        do {
            _ = try await CatalogSave.filament(draft, client: server.client()) { vendor in
                draft.useCreatedVendor(vendor)
            }
            Issue.record("Expected the filament creation to fail")
        } catch {
            #expect(draft.createdVendor?.id == 1)
            #expect(draft.vendorID == 1)
            #expect(!draft.createsVendor)
        }
        _ = try? await CatalogSave.filament(draft, client: server.client())
        #expect(server.requests.filter { $0.target == "/api/v1/vendor" }.count == 1)
        let last = try #require(server.requests.last)
        let object = try JSONSerialization.jsonObject(with: last.body) as? [String: Any]
        #expect(object?["vendor_id"] as? Int == 1)
    }

    @MainActor @Test func listLoadReportsErrorsAndKeepsFilter() async throws {
        let state = CatalogStub()
        state.setFilaments([CatalogData.filament()])
        let server = CatalogData.server(state)
        let model = CatalogListModel()
        model.filamentFilter.search = "Black"
        let snapshot = await model.load(client: server.client())
        #expect(snapshot?.filaments.count == 1)
        #expect(model.loaded)
        #expect(model.filamentFilter.search == "Black")

        let offline = StubServer { _ in .fail(.cannotConnectToHost) }
        let failed = await model.load(client: offline.client())
        #expect(failed == nil)
        #expect(model.error != nil)
        #expect(!model.loading)
    }

    @Test func patchEncoding() throws {
        var patch = CatalogPatch()
        patch.set("name", "A")
        patch.set("price", number: nil)
        #expect(try canonical(patch) == NSDictionary(dictionary: ["name": "A", "price": NSNull()]))
    }
}
