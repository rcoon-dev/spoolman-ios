// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

private final class PagingBackend: @unchecked Sendable {
    private let lock = NSLock()
    private var data: [Spool]
    private var log: [[String: String]] = []
    private var includeTotal = true
    private var failNext = false

    static func make(_ count: Int) -> [Spool] {
        guard count > 0 else { return [] }
        return (1...count).map { id in
            let material = id % 2 == 0 ? "PLA" : "PETG"
            let filament = Filament(id: id % 2 + 1, name: "Filament", vendor: Vendor(id: 1, name: "Acme"),
                                    material: material)
            return Spool(id: id, filament: filament, remainingWeight: Double(id * 10),
                         location: id % 5 == 0 ? nil : "Shelf", archived: id % 10 == 0)
        }
    }

    init(_ count: Int) { data = Self.make(count) }

    func update(_ body: (inout [Spool]) -> Void) {
        lock.lock()
        body(&data)
        lock.unlock()
    }

    func setIncludeTotal(_ value: Bool) {
        lock.lock()
        includeTotal = value
        lock.unlock()
    }

    func failFollowingRequest() {
        lock.lock()
        failNext = true
        lock.unlock()
    }

    var requests: [[String: String]] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func clearLog() {
        lock.lock()
        log = []
        lock.unlock()
    }

    func reply(_ seen: StubServer.Seen) -> StubServer.Reply {
        let components = URLComponents(string: seen.target)
        var params: [String: String] = [:]
        for item in components?.queryItems ?? [] { params[item.name] = item.value ?? "" }
        lock.lock()
        if components?.path.hasSuffix("/material") == true {
            lock.unlock()
            return .json(200, #"["PLA","plA","PLA+","PETG"]"#)
        }
        if components?.path.hasSuffix("/vendor") == true {
            lock.unlock()
            let data = (try? JSONEncoder().encode([Vendor(id: 1, name: "Acme"), Vendor(id: 2, name: "ACME")])) ?? Data()
            return .data(200, data)
        }
        log.append(params)
        if failNext {
            failNext = false
            lock.unlock()
            return .fail(.networkConnectionLost)
        }
        let all = data
        let totalHeader = includeTotal
        lock.unlock()

        var result = all
        if params["allow_archived"] != "true" { result = result.filter { !$0.archived } }
        if let material = params["filament.material"] {
            result = result.filter { Self.matches($0.filament.material, material) }
        }
        if let location = params["location"] {
            result = result.filter { Self.matches($0.location, location) }
        }
        if let vendors = params["filament.vendor.id"] {
            let ids = Set(vendors.split(separator: ",").compactMap { Int($0) })
            result = result.filter { $0.filament.vendor.map { ids.contains($0.id) } ?? false }
        }
        if params["sort"] == "remaining_weight:asc,id:desc" {
            result.sort(by: SpoolSort.leastRemaining.areInIncreasingOrder)
        } else {
            result.sort { $0.id > $1.id }
        }
        let total = result.count
        let offset = Int(params["offset"] ?? "0") ?? 0
        let limit = Int(params["limit"] ?? "") ?? result.count
        let page = Array(result.dropFirst(offset).prefix(limit))
        let encoded = String(decoding: (try? JSONEncoder().encode(page)) ?? Data(), as: UTF8.self)
        return .jsonHeaders(200, encoded, totalHeader ? ["X-Total-Count": String(total)] : [:])
    }

    private static func matches(_ value: String?, _ filter: String) -> Bool {
        if filter.isEmpty { return (value ?? "").isEmpty }
        let terms = filter.split(separator: ",").map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        return terms.contains(value ?? "")
    }
}

@Suite
@MainActor
struct SpoolPagerTests {
    private func make(_ count: Int, size: Int = 10) -> (PagingBackend, StubServer, SpoolPager) {
        let backend = PagingBackend(count)
        let server = StubServer { backend.reply($0) }
        let pager = SpoolPager(client: server.client(), pageSize: size, searchDelay: .zero)
        return (backend, server, pager)
    }

    private func loadAll(_ pager: SpoolPager) async {
        var guardCount = 0
        while pager.hasMore && guardCount < 100 {
            await pager.loadMore()
            guardCount += 1
            if pager.loadError != nil { break }
        }
    }

    private func ids(_ pager: SpoolPager) -> [Int] { pager.visible().map(\.id) }

    @Test func buildsFilteredSortedRequests() async throws {
        let filter = SpoolFilter(search: "ignored words", showArchived: false, material: "PLA",
                                 vendor: "acme", location: "Shelf, A", sort: .leastRemaining)
        let request = SpoolPagingRequest.make(
            filter: filter, pageSize: 25, offset: 50,
            materials: ["PLA", "plA", "PLA+"],
            vendors: [Vendor(id: 1, name: "Acme"), Vendor(id: 2, name: "ACME"), Vendor(id: 3, name: "Acme Two")])
        let items = request.items
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(value("limit") == "25")
        #expect(value("offset") == "50")
        #expect(value("sort") == "remaining_weight:asc,id:desc")
        #expect(value("allow_archived") == nil)
        #expect(value("filament.material") == #""PLA","plA""#)
        #expect(value("filament.vendor.id") == "1,2")
        #expect(value("location") == #""Shelf, A""#)
        #expect(items.filter { $0.name == "location" }.count == 1)
        #expect(request.isExact)

        let none = SpoolPagingRequest.make(filter: SpoolFilter(showArchived: true, location: ""), pageSize: 100)
        #expect(none.items.contains(URLQueryItem(name: "location", value: "")))
        #expect(none.items.contains(URLQueryItem(name: "allow_archived", value: "true")))

        let quoted = SpoolPagingRequest.make(filter: SpoolFilter(location: #"The "big" shelf"#), pageSize: 100)
        #expect(!quoted.isExact)

        let sorts: [SpoolSort: String] = [
            .newest: "id:desc",
            .lastUsed: "last_used:desc,id:desc",
            .leastRemaining: "remaining_weight:asc,id:desc",
            .name: "filament.combined_name:asc,id:desc",
            .location: "location:asc,id:desc",
        ]
        for sort in SpoolSort.allCases { #expect(sort.serverSort == sorts[sort]) }
    }

    @Test(arguments: [0, 3, 10])
    func smallServerLoadsOnceAndFiltersOnDevice(count: Int) async throws {
        let (backend, server, pager) = make(count)
        try await pager.reload()
        #expect(!pager.isPaged)
        #expect(!pager.hasMore)
        #expect(pager.items == PagingBackend.make(count).sorted { $0.id > $1.id })
        await pager.setFilter(SpoolFilter(search: "PETG", sort: .location))
        await pager.loadMore()
        #expect(pager.visible() == SpoolFilter(search: "PETG", sort: .location).apply(PagingBackend.make(count)))
        #expect(backend.requests.count == 1)
        #expect(backend.requests.first?["limit"] == "10")
        #expect(backend.requests.first?["offset"] == "0")
        _ = server
    }

    @Test func loadsEveryPageOnce() async throws {
        let (backend, server, pager) = make(45)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        #expect(pager.isPaged)
        #expect(ids(pager) == Array((36...45).reversed()))
        #expect(pager.totalCount == 45)
        #expect(pager.serverCount == 45)
        #expect(backend.requests.count == 1)

        await pager.loadMore()
        #expect(ids(pager) == Array((26...45).reversed()))
        await loadAll(pager)
        #expect(ids(pager) == Array((1...45).reversed()))
        #expect(!pager.hasMore)
        let count = backend.requests.count
        await pager.loadMore()
        #expect(backend.requests.count == count)
        _ = server
    }

    @Test func exactMultipleOfPageSizeEndsWithoutExtraRequest() async throws {
        let (backend, server, pager) = make(30)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        await loadAll(pager)
        #expect(pager.items.count == 30)
        #expect(backend.requests.count == 3)
        _ = server
    }

    @Test func missingTotalHeaderFallsBackToPageLength() async throws {
        let (backend, server, pager) = make(23)
        backend.setIncludeTotal(false)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        #expect(pager.isPaged)
        await loadAll(pager)
        #expect(ids(pager) == Array((1...23).reversed()))
        _ = server
    }

    @Test func refreshResetsToFirstPageAndCanReturnToSmallMode() async throws {
        let (backend, server, pager) = make(35)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        await pager.loadMore()
        await pager.loadMore()
        #expect(pager.items.count == 30)
        try await pager.reload()
        #expect(ids(pager) == Array((26...35).reversed()))
        // A spool that was open in a detail screen is still available.
        #expect(pager.spool(10)?.id == 10)

        backend.update { $0 = Array($0.prefix(4)) }
        try await pager.reload()
        #expect(!pager.isPaged)
        #expect(ids(pager) == [4, 3, 2, 1])
        _ = server
    }

    @Test func filtersAndSortsOnServer() async throws {
        let (backend, server, pager) = make(60)
        try await pager.reload()
        #expect(pager.visible().allSatisfy { !$0.archived })

        await pager.setFilter(SpoolFilter(showArchived: true, material: "PLA", vendor: "Acme",
                                          sort: .leastRemaining))
        let request = try #require(backend.requests.last)
        #expect(request["offset"] == "0")
        #expect(request["filament.material"] == #""PLA","plA""#)
        #expect(request["filament.vendor.id"] == "1,2")
        #expect(request["sort"] == "remaining_weight:asc,id:desc")
        #expect(pager.totalCount == 30)
        await loadAll(pager)
        #expect(ids(pager) == Array(stride(from: 2, through: 60, by: 2)))

        await pager.setFilter(SpoolFilter(location: ""))
        await loadAll(pager)
        #expect(ids(pager) == [55, 45, 35, 25, 15, 5])
        #expect(pager.totalCount == 6)
        _ = server
    }

    @Test func searchScansLaterPages() async throws {
        let (_, server, pager) = make(80)
        try await pager.reload()
        await pager.setFilter(SpoolFilter(search: "#3", showArchived: true))
        // #3 and #30...#39 contain "#3".
        #expect(ids(pager) == [39, 38, 37, 36, 35, 34, 33, 32, 31, 30])
        #expect(pager.hasMore)
        await loadAll(pager)
        #expect(ids(pager) == [39, 38, 37, 36, 35, 34, 33, 32, 31, 30, 3])
        #expect(!pager.hasMore)

        await pager.setFilter(SpoolFilter(search: "no such spool", showArchived: true))
        #expect(pager.visible().isEmpty)
        #expect(!pager.hasMore)

        await pager.setFilter(SpoolFilter(search: "PETG", showArchived: true))
        #expect(pager.visible().count == 10)
        #expect(pager.hasMore)
        #expect(pager.matchingCount == nil)
        await loadAll(pager)
        #expect(pager.visible().count == 40)
        _ = server
    }

    @Test func remoteDeletionDoesNotSkipRows() async throws {
        let (backend, server, pager) = make(40)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        backend.update { $0.removeAll { $0.id == 39 || $0.id == 38 } }
        await pager.loadMore()
        await loadAll(pager)
        #expect(ids(pager) == (1...40).reversed().filter { $0 != 39 && $0 != 38 })
        _ = server
    }

    @Test func remoteInsertionAndReorderingDoNotDuplicateOrSkip() async throws {
        let (backend, server, pager) = make(40)
        await pager.setFilter(SpoolFilter(showArchived: true, sort: .leastRemaining))
        try await pager.reload()
        #expect(ids(pager) == Array(1...10))

        // Swap one loaded and one unloaded spool: the total stays the same.
        backend.update { data in
            let a = data.firstIndex { $0.id == 10 }!
            let b = data.firstIndex { $0.id == 40 }!
            data[a].remainingWeight = 2000
            data[b].remainingWeight = 0
        }
        await pager.loadMore()
        await loadAll(pager)
        let expected: [Int] = [40] + Array(1...9) + Array(11...39) + [10]
        #expect(ids(pager) == expected)

        try await pager.reload()
        backend.update { data in
            var added = data[0]
            added.id = 41
            added.remainingWeight = -1
            data.append(added)
        }
        await loadAll(pager)
        let expectedAfterInsert: [Int] = [41, 40] + Array(1...9) + Array(11...39) + [10]
        #expect(ids(pager) == expectedAfterInsert)
        #expect(Set(ids(pager)).count == ids(pager).count)
        _ = server
    }

    @Test func localChangesStayConsistentAcrossPages() async throws {
        let (backend, server, pager) = make(40)
        try await pager.reload()
        let first = ids(pager)
        #expect(first == [39, 38, 37, 36, 35, 34, 33, 32, 31, 29])

        // Delete a loaded spool.
        backend.update { $0.removeAll { $0.id == 39 } }
        pager.remove(39)
        #expect(pager.spool(39) == nil)

        // Archive a loaded spool.
        var archived = try #require(pager.spool(38))
        archived.archived = true
        backend.update { data in
            if let i = data.firstIndex(where: { $0.id == 38 }) { data[i].archived = true }
        }
        pager.upsert(archived)
        #expect(!ids(pager).contains(38))
        #expect(pager.spool(38)?.archived == true)

        // Create a spool.
        var created = PagingBackend.make(1)[0]
        created.id = 41
        backend.update { $0.append(created) }
        pager.upsert(created)
        #expect(ids(pager).first == 41)
        #expect(pager.serverCount == 40)

        await loadAll(pager)
        let expected = [41] + (1...37).reversed().filter { $0 % 10 != 0 }
        #expect(ids(pager) == expected)
        _ = server
    }

    @Test func failedNextPageKeepsRowsAndRetries() async throws {
        let (backend, server, pager) = make(25)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        let first = ids(pager)
        backend.failFollowingRequest()
        await pager.loadMore()
        #expect(pager.loadError != nil)
        #expect(ids(pager) == first)
        #expect(pager.hasMore)
        await pager.retry()
        #expect(pager.loadError == nil)
        #expect(ids(pager) == Array((6...25).reversed()))

        backend.failFollowingRequest()
        await pager.setFilter(SpoolFilter(material: "PLA"))
        #expect(pager.loadError != nil)
        #expect(pager.visible().isEmpty)
        await pager.retry()
        #expect(pager.loadError == nil)
        #expect(!pager.visible().isEmpty)
        #expect(pager.visible().allSatisfy { $0.filament.material == "PLA" && !$0.archived })
        _ = server
    }

    @MainActor
    private final class Gate {
        var entered = false
        var continuation: CheckedContinuation<Void, Never>?

        func hold(_ pager: SpoolPager) {
            pager.afterFetch = { [weak self, weak pager] _ in
                guard let self else { return }
                pager?.afterFetch = nil
                await withCheckedContinuation { continuation in
                    self.continuation = continuation
                    self.entered = true
                }
            }
        }

        func wait() async throws {
            for _ in 0..<500 {
                if entered { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("The request did not start")
        }

        func release() {
            continuation?.resume()
            continuation = nil
        }
    }

    @Test func staleResponsesAreIgnoredAndDuplicateLoadsAreSuppressed() async throws {
        let (backend, server, pager) = make(40)
        await pager.setFilter(SpoolFilter(showArchived: true))
        try await pager.reload()
        backend.clearLog()

        let gate = Gate()
        gate.hold(pager)
        let next = Task { await pager.loadMore() }
        try await gate.wait()
        await pager.loadMore()
        #expect(backend.requests.count == 1)

        await pager.setFilter(SpoolFilter(showArchived: true, location: ""))
        #expect(ids(pager) == [40, 35, 30, 25, 20, 15, 10, 5])
        gate.release()
        await next.value
        #expect(ids(pager) == [40, 35, 30, 25, 20, 15, 10, 5])
        #expect(!pager.isLoadingMore)

        let refreshGate = Gate()
        refreshGate.hold(pager)
        let refresh = Task { try await pager.reload() }
        try await refreshGate.wait()
        backend.update { $0.removeAll { $0.id == 40 } }
        pager.remove(40)
        refreshGate.release()
        try await refresh.value
        #expect(ids(pager) == [35, 30, 25, 20, 15, 10, 5])
        _ = server
    }

    @Test func locationSortPutsMissingLocationsLast() async throws {
        let (backend, server, pager) = make(0)
        backend.update { data in
            data = PagingBackend.make(12)
            for index in data.indices {
                data[index].archived = false
                data[index].location = index < 3 ? "" : "Shelf"
            }
        }
        // The fake server keeps newest-first order unless sorting by remaining weight.
        try await pager.reload()
        await pager.setFilter(SpoolFilter(showArchived: true, sort: .location))
        #expect(ids(pager) == [12, 11, 10, 9, 8, 7, 6, 5, 4])
        await loadAll(pager)
        #expect(ids(pager) == [12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1])
        _ = server
    }
}
