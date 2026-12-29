// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

struct ExternalFilamentTests {
    func catalog() throws -> [ExternalFilament] {
        try Fixture.decode([ExternalFilament].self, "external_filaments")
    }

    func item(_ text: String) throws -> ExternalFilament {
        try JSONDecoder().decode(ExternalFilament.self, from: Data(text.utf8))
    }

    func query(_ seen: StubServer.Seen) -> [String: String] {
        let components = URLComponents(string: "http://example.com" + seen.target)
        return Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                          uniquingKeysWith: { _, last in last })
    }

    @Test func decodesRecordedCatalog() throws {
        let items = try catalog()
        #expect(items.count == 8)
        let single = items[0]
        #expect(single.id == "polymaker_pla_panchromacelestialblue_1000_175_c")
        #expect(single.manufacturer == "Polymaker")
        #expect(single.name == "Panchroma™ Celestial Blue")
        #expect(single.spoolType == "cardboard")
        #expect(single.pattern == "sparkle")
        #expect(single.extruderTemp == nil)
        #expect(single.colors == ["6ADCF7"])
        let multi = items[2]
        #expect(multi.colorHex == nil)
        #expect(multi.colors == ["DF6360", "F69875"])
        #expect(multi.multiColorDirection == .longitudinal)
        #expect(items[3].spoolWeight == nil)
        #expect(items[3].extruderTemp == 260)
        #expect(items[4].colors == ["00FFFFFF"])
    }

    @Test func decodesNullsAndFutureAttributes() throws {
        let value = try item(#"{"id":"x","manufacturer":"Example","name":"Clear","material":"PETG","density":1.27,"weight":750,"spool_weight":null,"diameter":2.85,"color_hex":null,"color_hexes":null,"finish":"satin","translucent":true,"multi_color_direction":null,"future":1}"#)
        #expect(value.spoolWeight == nil)
        #expect(value.translucent)
        #expect(!value.glow)
        #expect(value.colors.isEmpty)
        let draft = value.draft(vendors: [])
        #expect(draft.colorHex.isEmpty)
        #expect(draft.problems.isEmpty)
        #expect(throws: (any Error).self) {
            try item(#"{"id":"broken","name":"No density"}"#)
        }
    }

    @Test func mapsSingleColorAndMatchesVendor() throws {
        let items = try catalog()
        let vendor = Vendor(id: 7, name: "  filament   UNGER ")
        let draft = items[3].draft(vendors: [Vendor(id: 1, name: "Other"), vendor])
        #expect(draft.vendor == .existing(7))
        #expect(draft.name == "Blau")
        #expect(draft.material == "ABS+")
        let body = try draft.request(vendorID: nil)
        #expect(body.vendorID == 7)
        #expect(body.density == items[3].density)
        #expect(body.diameter == items[3].diameter)
        #expect(body.weight == 800)
        #expect(body.spoolWeight == nil)
        #expect(body.settingsExtruderTemp == 260)
        #expect(body.settingsBedTemp == 100)
        #expect(body.colorHex == "005187")
        #expect(body.multiColorHexes == nil)
        #expect(body.externalID == items[3].id)
        let json = try Fixture.object(body)
        #expect(json["external_id"] as? String == items[3].id)
    }

    @Test func mapsMultipleColorsAndAllowsSingleColorInstead() throws {
        let items = try catalog()
        var draft = items[2].draft(vendors: [], vendor: .new("3DHoJor"))
        #expect(draft.vendor == .new("3DHoJor"))
        #expect(draft.hasMultipleColors)
        let body = try draft.request(vendorID: 4)
        #expect(body.vendorID == 4)
        #expect(body.colorHex == nil)
        #expect(body.multiColorHexes == "DF6360,F69875")
        #expect(body.multiColorDirection == .longitudinal)
        #expect(body.spoolWeight == 168.7)

        let coaxial = try items[5].draft(vendors: []).request(vendorID: nil)
        #expect(coaxial.multiColorDirection == .coaxial)

        draft.useSingleColor()
        let single = try draft.request(vendorID: 4)
        #expect(!draft.hasMultipleColors)
        #expect(single.colorHex == "DF6360")
        #expect(single.multiColorHexes == nil)
        #expect(single.multiColorDirection == nil)
    }

    @Test func validatesEditedMultipleColors() throws {
        var draft = try catalog()[2].draft(vendors: [])
        draft.imported.multiColorHexes = "DF6360,nope"
        #expect(!draft.problems.isEmpty)
        draft.imported.multiColorHexes = "DF6360"
        #expect(!draft.problems.isEmpty)
        draft.imported.multiColorHexes = ""
        #expect(!draft.problems.isEmpty)
        draft.imported.multiColorHexes = "#df6360, f69875"
        #expect(try draft.request(vendorID: nil).multiColorHexes == "DF6360,F69875")
        draft.colorHex = "000000"
        #expect(!draft.problems.isEmpty)
        draft.colorHex = ""
        draft.imported.multiColorDirection = nil
        #expect(draft.problems.contains("Choose how the colours run along the filament."))
    }

    @Test func everyRecordedEntryPreservesCatalogValues() throws {
        for entry in try catalog() {
            let draft = entry.draft(vendors: [])
            #expect(draft.problems.isEmpty)
            let body = try draft.request(vendorID: nil)
            #expect(body.name == entry.name)
            #expect(body.material == entry.material)
            #expect(body.density == entry.density)
            #expect(body.diameter == entry.diameter)
            #expect(body.weight == entry.weight)
            #expect(body.spoolWeight == entry.spoolWeight)
            #expect(body.settingsExtruderTemp == entry.extruderTemp)
            #expect(body.settingsBedTemp == entry.bedTemp)
            #expect(body.colorHex == entry.colorHex.flatMap(HexColor.normalize))
            #expect(body.externalID == entry.id)
        }
        #expect(try catalog()[6].draft(vendors: []).density == "1.1965")
    }

    @Test func reimportClearsPreviousCatalogValuesAndKeepsUserPrice() throws {
        let items = try catalog()
        var original = FilamentDraft()
        #expect(!original.hasFilamentDetails)
        original.price = "24.50"
        original.articleNumber = "A-1"
        let first = items[2].draft(vendors: [], vendor: .new("3DHoJor"), replacing: original)
        #expect(first.hasFilamentDetails)
        let second = items[0].draft(vendors: [Vendor(id: 3, name: "Polymaker")], replacing: first)
        #expect(second.vendor == .existing(3))
        #expect(!second.hasMultipleColors)
        #expect(second.imported.multiColorDirection == nil)
        #expect(second.colorHex == "6ADCF7")
        #expect(second.extruderTemp.isEmpty)
        #expect(second.bedTemp.isEmpty)
        #expect(second.price == "24.50")
        #expect(second.articleNumber == "A-1")

        var manual = second
        manual.setMaterial("PETG")
        #expect(manual.material == "PETG")
        #expect(manual.density == "1.27")
        #expect(manual.extruderTemp == "240")
    }

    @Test func vendorMatchingDoesNotCreateOrGuess() throws {
        let entry = try item(##"{"id":"x","manufacturer":"  Example Works ","name":"Red","material":"PLA","density":1.24,"weight":1000,"diameter":1.75,"color_hexes":["#abcdef"]}"##)
        #expect(entry.vendorMatch([Vendor(id: 1, name: "Example Works Plus")]) == .missing("Example Works"))
        #expect(entry.draft(vendors: []).vendor == .none)
        let preferred = Vendor(id: 3, name: "Example Works")
        #expect(entry.vendorMatch([Vendor(id: 2, name: "example works"), preferred]) == .existing(preferred))
        let draft = entry.draft(vendors: [])
        #expect(draft.colorHex == "ABCDEF")
        #expect(!draft.hasMultipleColors)

        let unnamed = try item(#"{"id":"y","manufacturer":"","name":"Red","material":"PLA","density":1.24,"weight":1000,"diameter":1.75}"#)
        #expect(unnamed.vendorMatch([]) == .none)
        let existing = Filament(id: 9, externalID: "x")
        #expect(entry.existingFilament(in: [existing])?.id == 9)
        #expect(unnamed.existingFilament(in: [existing]) == nil)

        let manual = try Fixture.object(FilamentCreate(density: 1.24, diameter: 1.75))
        #expect(manual["external_id"] == nil)
    }

    @Test func localSearchMatchesAllWordsAndPages() throws {
        let items = try catalog()
        #expect(ExternalFilamentSearch.filter(items, query: "  POLYMAKER\tpla ").map(\.id)
                == [items[0].id, items[1].id])
        #expect(ExternalFilamentSearch.filter(items, query: "pla+").map(\.id).contains(items[7].id))
        #expect(ExternalFilamentSearch.filter(items, query: " \n ").isEmpty)
        let page = ExternalFilamentSearch.page(items, query: "pla", limit: 2, offset: 1)
        let all = ExternalFilamentSearch.filter(items, query: "pla")
        #expect(page.items == Array(all[1...2]))
        #expect(page.totalCount == all.count)
    }

    @Test func searchSendsEncodedQueryAndProxyCredentials() async throws {
        let data = try Fixture.data("external_filaments")
        let stub = StubServer { _ in .data(200, data) }
        let client = stub.client(credentials: ProxyCredentials(name: "X-Api-Key", value: "test-key"),
                                 path: "/spoolman")
        let page = try await client.searchExternalFilaments("  PLA+  & red ", limit: 500, offset: -2)
        #expect(page.items.count == 8)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "GET")
        #expect(seen.target.hasPrefix("/spoolman/api/v1/external/filament/search?"))
        #expect(query(seen) == ["query": "PLA+ & red", "limit": "100", "offset": "0"])
        #expect(seen.target.contains("PLA%2B"))
        #expect(seen.headers.contains { $0.key.lowercased() == "x-api-key" && $0.value == "test-key" })
        #expect(!seen.target.contains("test-key"))

        let blank = try await client.searchExternalFilaments("   ")
        #expect(blank.items.isEmpty)
        #expect(stub.requests.count == 1)
    }

    @Test func distinguishesNoMatchesFromUnavailableCatalog() async throws {
        let materials = String(decoding: try Fixture.data("external_materials"), as: UTF8.self)
        let available = StubServer { seen in
            seen.target.contains("/external/material")
                ? .json(200, materials) : .jsonHeaders(200, "[]", ["X-Total-Count": "0"])
        }
        let empty = try await available.client().searchExternalFilaments("nothing")
        #expect(empty.items.isEmpty)
        #expect(empty.totalCount == 0)

        let disabled = StubServer { seen in
            if seen.target.contains("/external/filament/search") {
                return .jsonHeaders(200, "[]", ["X-Total-Count": "0"])
            }
            return .typed(500, "text/plain", "Internal Server Error")
        }
        await #expect(throws: ExternalCatalogUnavailable()) {
            try await disabled.client().searchExternalFilaments("pla")
        }
        await #expect(throws: ExternalCatalogUnavailable()) {
            try await disabled.client().checkExternalCatalog()
        }
    }

    @Test func olderServerFallsBackToFullCatalog() async throws {
        let data = try Fixture.data("external_filaments")
        let stub = StubServer { seen in
            seen.target.contains("/external/filament/search")
                ? .json(404, #"{"detail":"Not Found"}"#) : .data(200, data)
        }
        let page = try await stub.client().searchExternalFilaments("polymaker", limit: 1, offset: 1)
        #expect(try page.items == [catalog()[1]])
        #expect(page.totalCount == 2)
        #expect(stub.requests.map(\.target).last == "/api/v1/external/filament")

        let missing = StubServer { _ in .json(404, #"{"detail":"Not Found"}"#) }
        await #expect(throws: ExternalCatalogUnavailable()) {
            try await missing.client().searchExternalFilaments("pla")
        }
    }

    @Test func preservesAuthenticationAndConnectionErrors() async throws {
        let auth = StubServer { _ in .json(401, "{}") }
        await #expect(throws: SpoolmanError.needsCredentials) {
            try await auth.client().searchExternalFilaments("pla")
        }
        let offline = StubServer { _ in .fail(.notConnectedToInternet) }
        await #expect(throws: SpoolmanError.unreachable("You're offline.")) {
            try await offline.client().searchExternalFilaments("pla")
        }
        let server = StubServer { _ in .json(503, #"{"message":"Unavailable"}"#) }
        await #expect(throws: ExternalCatalogUnavailable()) {
            try await server.client().searchExternalFilaments("pla")
        }
    }
}

@MainActor
struct ExternalFilamentSearchModelTests {
    @Test func pagesAndResetsForNewSearch() async throws {
        let all = try JSONSerialization.jsonObject(with: Fixture.data("external_filaments")) as! [[String: Any]]
        let encoded = try all.map { try JSONSerialization.data(withJSONObject: $0) }
        let stub = StubServer { seen in
            let components = URLComponents(string: "http://example.com" + seen.target)!
            let values = components.queryItems ?? []
            let q = values.first { $0.name == "query" }?.value ?? ""
            let offset = Int(values.first { $0.name == "offset" }?.value ?? "0") ?? 0
            let limit = Int(values.first { $0.name == "limit" }?.value ?? "20") ?? 20
            if seen.target.contains("/external/material") {
                return .typed(500, "text/plain", "Internal Server Error")
            }
            let selected = q == "missing" ? [] : Array(encoded.dropFirst(offset).prefix(limit))
            let body = "[" + selected.map { String(decoding: $0, as: UTF8.self) }.joined(separator: ",") + "]"
            return .jsonHeaders(200, body, ["X-Total-Count": q == "missing" ? "0" : String(encoded.count)])
        }
        let model = ExternalFilamentSearchModel(client: stub.client(), pageSize: 3)
        await model.search("pla")
        #expect(model.state == .results)
        #expect(model.items.count == 3)
        #expect(model.hasMore)
        #expect(model.totalCount == 8)

        await model.loadMore()
        await model.loadMore()
        #expect(model.items.count == 8)
        #expect(!model.hasMore)
        let count = stub.requests.count
        await model.loadMore()
        #expect(stub.requests.count == count)

        await model.search("missing")
        #expect(model.state == .failed(ExternalCatalogUnavailable.standard))
        #expect(model.items.isEmpty)
        await model.search("")
        #expect(model.state == .idle)
    }

    @Test func reportsSearchFailureAndUnavailableOpening() async throws {
        let offline = StubServer { _ in .fail(.cannotConnectToHost) }
        let model = ExternalFilamentSearchModel(client: offline.client())
        await model.checkAvailability()
        #expect(model.availabilityError != nil)
        await model.search("pla")
        guard case .failed(let message) = model.state else {
            Issue.record("expected a failed search")
            return
        }
        #expect(message.contains("enter the filament yourself"))

        let bad = StubServer { _ in .json(200, #"{"unexpected":true}"#) }
        let other = ExternalFilamentSearchModel(client: bad.client())
        await other.search("pla")
        #expect(other.state == .failed(SpoolmanError.decoding("").userMessage
                                       + " You can go back and enter the filament yourself."))
    }

    @Test func cancelledDebouncedSearchDoesNotSendRequest() async throws {
        let stub = StubServer { _ in .json(200, "[]") }
        let model = ExternalFilamentSearchModel(client: stub.client())
        let task = Task { await model.search("pla", debounce: .seconds(10)) }
        task.cancel()
        await task.value
        #expect(stub.requests.isEmpty)
        #expect(model.state == .idle)
    }
}
