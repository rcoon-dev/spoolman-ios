// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

extension ContractTests {
    @Test @MainActor func pagesThroughEverySpoolOnce() async throws {
        let client = try Contract.client()
        let tag = Contract.tag()
        let firstVendor = try await client.createVendor(VendorCreate(name: "Paging A \(tag)"))
        let secondVendor = try await client.createVendor(VendorCreate(name: "Paging B \(tag)"))
        let materialA = "PagingPLA\(tag)"
        let materialB = "pagingpla\(tag)"
        let a = try await client.createFilament(FilamentCreate(
            name: "Alpha", vendorID: firstVendor.id, material: materialA, density: 1.24, diameter: 1.75, weight: 1000))
        let b = try await client.createFilament(FilamentCreate(
            name: "Beta", vendorID: secondVendor.id, material: materialB, density: 1.24, diameter: 1.75, weight: 1000))
        let c = try await client.createFilament(FilamentCreate(
            name: "Gamma", vendorID: secondVendor.id, material: materialA + " Plus", density: 1.24, diameter: 1.75, weight: 1000))
        let filaments = [a, b, c]
        let shelf = "Shelf, \(tag)"

        var created: [Spool] = []
        do {
            for index in 0..<35 {
                let location: String?
                switch index % 5 {
                case 0: location = nil
                case 1: location = shelf
                default: location = "Bin \(tag)"
                }
                created.append(try await client.createSpool(SpoolCreate(
                    filamentID: filaments[index % 3].id,
                    remainingWeight: Double(100 + (index % 7) * 10),
                    location: location,
                    comment: "Paging \(tag) entry \(index)",
                    archived: index % 6 == 0)))
            }

            let baseline = try await client.spools(SpoolQuery(allowArchived: true, sort: "id:desc"))
            let expectedAll = baseline.items
            let pager = SpoolPager(client: client, pageSize: 8)

            func drain() async {
                var pages = 0
                while pager.hasMore && pager.loadError == nil && pages < 100 {
                    await pager.loadMore()
                    pages += 1
                }
                #expect(pager.loadError == nil)
                #expect(!pager.hasMore)
            }

            await pager.setFilter(SpoolFilter(showArchived: true))
            try await pager.reload()
            #expect(pager.isPaged)
            #expect(pager.visible().count == 8)
            #expect(pager.totalCount == expectedAll.count)
            #expect(pager.serverCount == expectedAll.count)
            await drain()
            let allIDs = pager.visible().map(\.id)
            #expect(allIDs == expectedAll.map(\.id))
            #expect(Set(allIDs).count == allIDs.count)

            let mine = Set(created.map(\.id))
            func ids(_ list: [Spool]) -> [Int] { list.filter { mine.contains($0.id) }.map(\.id) }

            // Every sort option is accepted by the server, with a stable tie-breaker.
            for sort in SpoolSort.allCases {
                let filter = SpoolFilter(showArchived: true, vendor: firstVendor.name, sort: sort)
                await pager.setFilter(filter)
                #expect(pager.loadError == nil)
                let expected = filter.apply(created)
                #expect(pager.totalCount == expected.count)
                await drain()
                let result = pager.visible().map(\.id)
                #expect(result.count == expected.count)
                #expect(Set(result) == Set(expected.map { $0.id }))
            }

            // Material and vendor matching is case-insensitive and exact, as on small servers.
            for filter in [
                SpoolFilter(material: materialA),
                SpoolFilter(showArchived: true, material: materialA),
                SpoolFilter(vendor: secondVendor.name, location: shelf),
                SpoolFilter(showArchived: true, material: materialA, location: shelf, sort: .leastRemaining),
                SpoolFilter(search: "#", showArchived: true),
            ] {
                var filter = filter
                if filter.search == "#" {
                    filter.search = "Paging \(tag)"
                }
                await pager.setFilter(filter)
                #expect(pager.loadError == nil)
                let expected = filter.apply(created)
                if filter.search.isEmpty { #expect(pager.totalCount == expected.count) }
                await drain()
                let result = pager.visible()
                #expect(ids(result).count == expected.count)
                #expect(Set(ids(result)) == Set(expected.map { $0.id }))
            }

            await pager.setFilter(SpoolFilter(showArchived: true, vendor: firstVendor.name, location: ""))
            await drain()
            #expect(pager.visible().map(\.id) == created.filter {
                $0.filament.id == a.id && ($0.location ?? "").isEmpty
            }.map(\.id).sorted(by: >))
            #expect(pager.totalCount == pager.visible().count)

            // Deletes against the real server between pages must not skip the shifted rows.
            await pager.setFilter(SpoolFilter(showArchived: true, vendor: secondVendor.name))
            try await pager.reload()
            let initial = pager.visible()
            #expect(initial.count == 8)
            let removed = try #require(initial.first)
            try await client.deleteSpool(removed.id)
            await drain()
            let secondIDs = created.filter { $0.filament.vendor?.id == secondVendor.id && $0.id != removed.id }
                .map(\.id).sorted(by: >)
            #expect(pager.visible().map(\.id) == secondIDs)
            #expect(pager.totalCount == secondIDs.count)

            await pager.setFilter(SpoolFilter(showArchived: true))
            try await pager.reload()
            #expect(pager.visible().count == 8)
        } catch {
            for spool in created { try? await client.deleteSpool(spool.id) }
            throw error
        }
        for spool in created { try? await client.deleteSpool(spool.id) }
    }
}
