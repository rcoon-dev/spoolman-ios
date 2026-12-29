// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

extension ContractTests {
    @Test func externalCatalogSearchAndImport() async throws {
        let client = try Contract.client()
        // Spoolman syncs the external catalog in the background after it starts.
        var available = false
        var lastError: Error?
        for _ in 0..<80 {
            do {
                try await client.checkExternalCatalog()
                available = true
                break
            } catch {
                lastError = error
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        if !available { throw lastError ?? ExternalCatalogUnavailable() }

        let first = try await client.searchExternalFilaments("polymaker PLA", limit: 1)
        let second = try await client.searchExternalFilaments("polymaker PLA", limit: 1, offset: 1)
        #expect(first.items.count == 1)
        #expect(second.items.count == 1)
        #expect(first.items.first?.id != second.items.first?.id)
        #expect((first.totalCount ?? 0) >= 2)
        #expect(first.totalCount == second.totalCount)
        #expect(ExternalFilamentSearch.filter(first.items, query: "polymaker pla") == first.items)

        let plus = try await client.searchExternalFilaments("PLA+")
        #expect(!plus.items.isEmpty)
        #expect(plus.items == ExternalFilamentSearch.filter(plus.items, query: "PLA+"))

        let none = try await client.searchExternalFilaments("zzzz-no-such-filament-" + Contract.tag())
        #expect(none.items.isEmpty)
        #expect(none.totalCount == 0)

        let single = try #require(first.items.first)
        let vendors = try await client.vendors().items
        var choice: VendorChoice?
        if case .missing(let name) = single.vendorMatch(vendors) { choice = .new(name) }
        let singleDraft = single.draft(vendors: vendors, vendor: choice)
        let created = try await SpoolCreation.run(SpoolDraft(filament: .new(singleDraft)), client: client)
        let saved = try await client.filament(try #require(created.filament).id)
        #expect(saved.externalID == single.id)
        #expect(saved.name == single.name)
        #expect(saved.material == single.material)
        #expect(saved.density == single.density)
        #expect(saved.diameter == single.diameter)
        #expect(saved.weight == single.weight)
        #expect(saved.spoolWeight == single.spoolWeight)
        #expect(saved.colorHex?.uppercased() == single.colorHex.flatMap(HexColor.normalize))
        #expect(saved.settingsExtruderTemp == single.extruderTemp)
        #expect(saved.settingsBedTemp == single.bedTemp)
        let vendorID = try #require(saved.vendor?.id)
        if choice != nil { #expect(!vendors.contains { $0.id == vendorID }) }

        let refreshed = try await client.vendors().items
        let next = try #require(second.items.first)
        let matched = next.draft(vendors: refreshed)
        #expect(matched.vendor == .existing(vendorID))
        let reused = try await SpoolCreation.run(SpoolDraft(filament: .new(matched)), client: client)
        #expect(reused.filament?.vendor?.id == vendorID)

        let recorded = try Fixture.decode([ExternalFilament].self, "external_filaments")
        let sample = try #require(recorded.first { ($0.colorHexes?.count ?? 0) > 1 })
        let found = try await client.searchExternalFilaments(
            "\(sample.manufacturer) \(sample.name)", limit: 100)
        let multi = try #require(found.items.first { ($0.colorHexes?.count ?? 0) > 1 })
        let multiDraft = multi.draft(vendors: refreshed, vendor: VendorChoice.none)
        let multiCreated = try await SpoolCreation.run(SpoolDraft(filament: .new(multiDraft)), client: client)
        let multiSaved = try await client.filament(try #require(multiCreated.filament).id)
        #expect(multiSaved.colorHex == nil)
        #expect(multiSaved.colors == multi.colors)
        #expect(multiSaved.multiColorDirection == multi.multiColorDirection)
        #expect(multiSaved.externalID == multi.id)

        let alpha = try #require(recorded.first { ($0.colorHex?.count ?? 0) == 8 })
        let alphaPage = try await client.searchExternalFilaments("\(alpha.manufacturer) \(alpha.name)")
        let alphaEntry = try #require(alphaPage.items.first { ($0.colorHex?.count ?? 0) == 8 })
        let alphaSaved = try await client.createFilament(
            try alphaEntry.draft(vendors: refreshed, vendor: VendorChoice.none).request(vendorID: nil))
        #expect(alphaSaved.colorHex == alphaEntry.colorHex.flatMap(HexColor.normalize))

        // Temperatures are separate from the colours; save an entry that has both set.
        let heated = try #require(recorded.first { $0.extruderTemp != nil && $0.bedTemp != nil && $0.spoolWeight == nil })
        let heatedPage = try await client.searchExternalFilaments("\(heated.manufacturer) \(heated.name)")
        let heatedEntry = try #require(heatedPage.items.first { $0.extruderTemp != nil && $0.bedTemp != nil })
        let heatedSaved = try await client.createFilament(
            try heatedEntry.draft(vendors: refreshed, vendor: VendorChoice.none).request(vendorID: nil))
        #expect(heatedSaved.settingsExtruderTemp == heatedEntry.extruderTemp)
        #expect(heatedSaved.settingsBedTemp == heatedEntry.bedTemp)
        #expect(heatedSaved.spoolWeight == heatedEntry.spoolWeight)
    }

    @Test(.enabled(if: Contract.env["SPOOLMAN_CONTRACT_EXTERNAL_DISABLED_URL"] != nil))
    func externalCatalogDisabled() async throws {
        let client = try Contract.client(url: Contract.env["SPOOLMAN_CONTRACT_EXTERNAL_DISABLED_URL"])
        await #expect(throws: ExternalCatalogUnavailable()) {
            try await client.checkExternalCatalog()
        }
        await #expect(throws: ExternalCatalogUnavailable()) {
            try await client.searchExternalFilaments("pla")
        }
        // Manual filament creation still works.
        var draft = FilamentDraft()
        draft.name = "Manual " + Contract.tag()
        draft.material = "PLA"
        let created = try await client.createFilament(try draft.request(vendorID: nil))
        #expect(created.externalID == nil)
    }

    @Test(.enabled(if: Contract.proxyURL != nil))
    func externalCatalogThroughProxy() async throws {
        let env = Contract.env
        let client = try Contract.client(
            credentials: ProxyCredentials(name: "X-Api-Key", value: env["SPOOLMAN_CONTRACT_PROXY_KEY"] ?? ""),
            url: Contract.proxyURL)
        for _ in 0..<80 {
            if (try? await client.checkExternalCatalog()) != nil { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let page = try await client.searchExternalFilaments("polymaker", limit: 2)
        #expect(page.items.count == 2)
        let all = try await client.externalFilaments()
        #expect(all.count >= 8)
    }
}
