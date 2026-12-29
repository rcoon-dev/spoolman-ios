// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

/// Live tests against a throwaway, unmodified Spoolman started by `scripts/contract-test.sh`.
/// Skipped unless `SPOOLMAN_CONTRACT_URL` is set.
enum Contract {
    static let env = ProcessInfo.processInfo.environment
    static let url = env["SPOOLMAN_CONTRACT_URL"]
    static let proxyURL = env["SPOOLMAN_CONTRACT_PROXY_URL"]
    static var enabled: Bool { url != nil }

    static func client(credentials: ProxyCredentials? = nil, url: String? = Contract.url) throws -> SpoolmanClient {
        SpoolmanClient(address: try ServerAddress(url ?? ""), credentials: { credentials })
    }

    /// A unique suffix so tests can run against a server other tests already used.
    static func tag() -> String { String(UUID().uuidString.prefix(8)) }

    /// Defines a spool extra field (the client has no route for this yet).
    static func defineSpoolField(_ key: String, type: String) async throws {
        let address = try ServerAddress(url ?? "")
        var request = URLRequest(url: address.url(["field", "spool", key]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"name":"\#(key)","field_type":"\#(type)"}"#.utf8)
        _ = try await URLSession.shared.data(for: request)
    }

    static func makeFilament(_ client: SpoolmanClient, weight: Double? = 1000, spoolWeight: Double? = nil,
                             vendorTare: Double? = 140) async throws -> Filament {
        let tag = tag()
        let vendor = try await client.createVendor(VendorCreate(name: "Contract \(tag)", emptySpoolWeight: vendorTare))
        return try await client.createFilament(FilamentCreate(
            name: "Test \(tag)", vendorID: vendor.id, material: "PLA", density: 1.24, diameter: 1.75,
            weight: weight, spoolWeight: spoolWeight, colorHex: "FF8800"))
    }
}

@Suite(.serialized, .enabled(if: Contract.enabled))
struct ContractTests {
    @Test func infoHealthAndCurrency() async throws {
        let client = try Contract.client()
        let info = try await client.info()
        #expect(!info.version.isEmpty)
        #expect(info.dbType == "sqlite")
        #expect(try await client.health().isHealthy)
        #expect(try await client.currency() == "EUR")
    }

    @Test func createsVendorFilamentAndSpool() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        #expect(filament.vendor?.emptySpoolWeight == 140)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id, location: "Shelf \(Contract.tag())"))
        #expect(spool.filament.id == filament.id)
        // Spoolman copies the filament's net weight, and the vendor tare via the filament.
        #expect(spool.initialWeight == 1000)
        #expect(spool.remainingWeight == 1000)
        #expect(spool.usedWeight == 0)
        #expect(spool.archived == false)
        #expect(try await client.spool(spool.id) == spool)
        try await client.deleteSpool(spool.id)
    }

    @Test func remainingWeightOnCreate() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id, remainingWeight: 420))
        #expect(spool.remainingWeight == 420)
        #expect(spool.usedWeight == 580)
        try await client.deleteSpool(spool.id)
    }

    @Test func useByWeightLengthAndPutBack() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        var updated = try await client.use(spool.id, .weight(12.5))
        #expect(abs(updated.usedWeight - 12.5) < 0.0001)
        #expect(updated.firstUsed != nil && updated.lastUsed != nil)
        updated = try await client.use(spool.id, .length(1000))
        let expected = 12.5 + FilamentMath.weight(fromLength: 1000, diameter: 1.75, density: 1.24)
        #expect(abs(updated.usedWeight - expected) < 0.0001)
        updated = try await client.use(spool.id, .weight(-5))
        #expect(abs(updated.usedWeight - (expected - 5)) < 0.0001)
        // Putting back more than was used stops at zero.
        updated = try await client.use(spool.id, .weight(-10_000))
        #expect(updated.usedWeight == 0)
        try await client.deleteSpool(spool.id)
    }

    @Test func measureFollowsSpoolmanRules() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client, spoolWeight: 140)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        // 1000 g net + 140 g tare; the scale reads 1100 → 960 g left.
        var updated = try await client.measure(spool.id, grossWeight: 1100)
        #expect(abs((updated.remainingWeight ?? 0) - 960) < 0.0001)
        // Heavier than full: Spoolman resets the initial weight and used to zero.
        updated = try await client.measure(spool.id, grossWeight: 1300)
        #expect(abs((updated.initialWeight ?? 0) - 1160) < 0.0001)
        #expect(updated.usedWeight == 0)
        // Lighter than the empty spool: the spool is used up.
        updated = try await client.measure(spool.id, grossWeight: 50)
        #expect(abs(updated.remainingWeight ?? -1) < 0.0001)
        try await client.deleteSpool(spool.id)
    }

    @Test func measureWithoutInitialWeightIsRefused() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client, weight: nil)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        #expect(spool.remainingWeight == nil)
        await #expect(throws: SpoolmanError.validation("Initial weight is not set.")) {
            _ = try await client.measure(spool.id, grossWeight: 500)
        }
        try await client.deleteSpool(spool.id)
    }

    @Test func useWithBothFieldsIsRejected() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        // The client cannot send both, so check the server's rule with a raw body.
        var request = client.request("PUT", ["spool", String(spool.id), "use"])
        request.httpBody = Data(#"{"use_weight":1,"use_length":1}"#.utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        await #expect(throws: SpoolmanError.validation("Only specify either use_weight or use_length.")) {
            _ = try await client.perform(request)
        }
        try await client.deleteSpool(spool.id)
    }

    @Test func patchArchiveAndLists() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let location = "Box \(Contract.tag())"
        let lot = "LOT-\(Contract.tag())"
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id, location: location,
                                                             lotNumber: lot, comment: "note"))
        var patch = SpoolPatch()
        patch.comment = .clear
        patch.price = .set(21.5)
        let patched = try await client.updateSpool(spool.id, patch)
        #expect(patched.comment == nil)
        #expect(patched.price == 21.5)
        #expect(patched.location == location)

        var query = SpoolQuery()
        query.location = location
        var page = try await client.spools(query)
        #expect(page.items.map(\.id) == [spool.id])
        #expect(page.totalCount == 1)

        _ = try await client.setArchived(spool.id, true)
        page = try await client.spools(query)
        #expect(page.items.isEmpty)
        query.allowArchived = true
        page = try await client.spools(query)
        #expect(page.items.first?.archived == true)
        _ = try await client.setArchived(spool.id, false)

        #expect(try await client.locations().contains(location))
        #expect(try await client.lotNumbers().contains(lot))
        #expect(try await client.materials().contains("PLA"))
        try await client.deleteSpool(spool.id)
    }

    @Test func patchLeavesExtraFieldsAlone() async throws {
        let client = try Contract.client()
        try await Contract.defineSpoolField("contract_note", type: "text")
        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id,
                                                             extra: ["contract_note": "\"keep me\""]))
        #expect(spool.extra["contract_note"] == "\"keep me\"")
        var patch = SpoolPatch()
        patch.location = .set("Elsewhere")
        let patched = try await client.updateSpool(spool.id, patch)
        #expect(patched.extra["contract_note"] == "\"keep me\"")
        #expect(try await client.extraFields("spool").contains { $0.key == "contract_note" })
        try await client.deleteSpool(spool.id)
    }

    @Test func deleteThenNotFound() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        try await client.deleteSpool(spool.id)
        do {
            _ = try await client.spool(spool.id)
            Issue.record("expected not found")
        } catch let error as SpoolmanError {
            guard case .notFound = error else { Issue.record("got \(error)"); return }
        }
    }

    @Test func filamentsAndVendorsList() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        var query = FilamentQuery()
        query.vendorIDs = [filament.vendor!.id]
        let page = try await client.filaments(query)
        #expect(page.items.map(\.id) == [filament.id])
        #expect(try await client.vendors().items.contains { $0.id == filament.vendor!.id })
        #expect(try await client.filament(filament.id).colors == ["FF8800"])
    }

    @Test func validationErrorShape() async throws {
        let client = try Contract.client()
        await #expect(throws: SpoolmanError.self) {
            _ = try await client.createSpool(SpoolCreate(filamentID: 987_654))
        }
        await #expect(throws: SpoolmanError.notFound("No spool with ID 987654 found.")) {
            _ = try await client.spool(987_654)
        }
    }

    @Test func spoolCreationWithNewVendorAndFilament() async throws {
        let client = try Contract.client()
        var filament = FilamentDraft()
        filament.name = "Draft \(Contract.tag())"
        filament.material = "PETG"
        filament.vendor = .new("Draft vendor \(Contract.tag())")
        filament.applyMaterialDefaults()
        filament.spoolWeight = "190"
        var draft = SpoolDraft(filament: .new(filament))
        draft.startingAmount = .remaining
        draft.amount = "640"
        draft.location = "Contract shelf"
        let result = try await SpoolCreation.run(draft, client: client)
        #expect(result.vendor != nil)
        #expect(result.filament?.density == 1.27)
        #expect(result.filament?.vendor?.id == result.vendor?.id)
        #expect(result.spool.remainingWeight == 640)
        #expect(result.spool.usedWeight == 360)
        #expect(result.spool.effectiveSpoolWeight == 190)
        #expect(result.spool.location == "Contract shelf")
    }

    @Test func editDraftRoundTrip() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(
            filamentID: filament.id, price: 20, location: "Edit shelf", lotNumber: "E1", comment: "Before"))
        var draft = SpoolEditDraft(spool)
        draft.location = ""
        draft.price = ""
        draft.comment = "After"
        draft.spoolWeight = "185"
        draft.usedWeight = "100"
        let edited = try await client.updateSpool(spool.id, try draft.patch())
        #expect(edited.location == nil)
        #expect(edited.price == nil)
        #expect(edited.comment == "After")
        #expect(edited.lotNumber == "E1")
        #expect(edited.spoolWeight == 185)
        #expect(edited.usedWeight == 100)
        #expect(edited.remainingWeight == 900)
        #expect(!SpoolEditDraft(edited).hasChanges)
    }

    @Test func usePreviewMatchesServer() async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client)
        var spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        for draft in [UseDraft(amount: "2.5", unit: .metres), UseDraft(amount: "37.2"),
                      UseDraft(amount: "1000", putBack: true), UseDraft(amount: "1200")] {
            let preview = try #require(draft.preview(for: spool))
            spool = try await client.use(spool.id, try #require(draft.request))
            #expect(abs(spool.usedWeight - preview.usedAfter) < 0.001)
            if let remaining = spool.remainingWeight, let expected = preview.remainingAfter {
                #expect(abs(remaining - max(0, expected)) < 0.001)
            }
        }
    }

    /// The local plan must agree with the server's `/measure` and with the PATCH fallback.
    @Test(arguments: [
        // (filament spool weight, vendor tare, spool tare, used before, readings)
        (nil as Double?, 140.0 as Double?, nil as Double?, 0.0, [1100.0, 1100.0, 1120.0, 900.0, 1300.0, 60.0]),
        (190, nil, nil, 250, [800, 1500, 100]),
        (nil, nil, nil, 100, [700, 1200, 0]),
        (nil, 140, 0, 0, [990, 1010]),
    ])
    func reweighPlanMatchesServer(filamentTare: Double?, vendorTare: Double?, spoolTare: Double?,
                                  usedBefore: Double, readings: [Double]) async throws {
        let client = try Contract.client()
        let filament = try await Contract.makeFilament(client, spoolWeight: filamentTare, vendorTare: vendorTare)
        var viaMeasure = try await client.createSpool(SpoolCreate(filamentID: filament.id, spoolWeight: spoolTare,
                                                                  usedWeight: usedBefore))
        var viaPatch = try await client.createSpool(SpoolCreate(filamentID: filament.id, spoolWeight: spoolTare,
                                                                usedWeight: usedBefore))
        for reading in readings {
            let plan = try ReweighPlan.make(spool: viaMeasure, grossWeight: reading).get()
            viaMeasure = try await client.measure(viaMeasure.id, grossWeight: reading)
            viaPatch = try await client.reweigh(viaPatch, grossWeight: reading, features: ServerFeatures(version: "0.16.0"))
            #expect(abs(viaMeasure.usedWeight - plan.usedAfter) < 0.001, "reading \(reading)")
            #expect(abs((viaMeasure.effectiveInitialWeight ?? -1) - plan.initialWeight) < 0.001, "reading \(reading)")
            #expect(abs((viaMeasure.remainingWeight ?? -1) - plan.remainingAfter) < 0.001, "reading \(reading)")
            #expect(abs(viaPatch.usedWeight - viaMeasure.usedWeight) < 0.001, "fallback, reading \(reading)")
            #expect(abs((viaPatch.remainingWeight ?? -1) - (viaMeasure.remainingWeight ?? -2)) < 0.001,
                    "fallback, reading \(reading)")
        }
    }

    @Test func connectionCheckLive() async throws {
        let report = await ConnectionCheck.run(try Contract.client())
        #expect(report.isOK)
        #expect(report.spoolCount != nil)
        if let proxy = Contract.proxyURL {
            let blocked = await ConnectionCheck.run(try Contract.client(url: proxy))
            #expect(blocked.outcome == .needsCredentials)
        }
    }

    @Test(.enabled(if: Contract.proxyURL != nil)) func behindBasicAuthProxy() async throws {
        let env = Contract.env
        let url = env["SPOOLMAN_CONTRACT_PROXY_URL"]
        await #expect(throws: SpoolmanError.needsCredentials) {
            _ = try await Contract.client(url: url).info()
        }
        let wrong = ProxyCredentials.make(.basic(username: "contract"), secret: "wrong")
        await #expect(throws: SpoolmanError.needsCredentials) {
            _ = try await Contract.client(credentials: wrong, url: url).info()
        }
        let basic = ProxyCredentials.make(.basic(username: env["SPOOLMAN_CONTRACT_PROXY_USER"] ?? ""),
                                          secret: env["SPOOLMAN_CONTRACT_PROXY_PASSWORD"])
        let viaBasic = try Contract.client(credentials: basic, url: url)
        #expect(try await viaBasic.info().version.isEmpty == false)
        #expect(try await viaBasic.spools().totalCount != nil)
        let header = ProxyCredentials.make(.header(name: "X-Api-Key"), secret: env["SPOOLMAN_CONTRACT_PROXY_KEY"])
        #expect(try await Contract.client(credentials: header, url: url).health().isHealthy)
        // Pointing at the proxy root (no base path) is not Spoolman.
        let root = url.map { $0.replacingOccurrences(of: "/spoolman", with: "") }
        await #expect(throws: SpoolmanError.notSpoolman) {
            _ = try await Contract.client(credentials: basic, url: root).info()
        }
    }
}

// MARK: - Websocket

/// Collects events from a live websocket contract test.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SpoolmanEvent] = []

    func add(_ event: SpoolmanEvent) {
        lock.lock(); items.append(event); lock.unlock()
    }

    var events: [SpoolmanEvent] {
        lock.lock(); defer { lock.unlock() }
        return items
    }

    func spoolEvents(_ id: Int) -> [(SpoolmanEventType, Spool)] {
        events.compactMap {
            if case .spool(let type, let spool) = $0, spool.id == id { return (type, spool) }
            return nil
        }
    }
}

extension ContractTests {
    /// The root websocket delivers added, updated, and deleted spool events whose payloads
    /// match the REST responses, through the real URLSession transport.
    @Test func websocketDeliversSpoolEvents() async throws {
        let client = try Contract.client()
        let log = EventLog()
        #if canImport(Glibc)
        // Linux URLSession cannot open websockets; see POSIXWebSocket.swift.
        let live = LiveUpdates(client: client, transport: POSIXWebSocketTransport())
        #else
        let live = LiveUpdates(client: client)
        #endif
        let task = Task { await live.run { if case .event(let event) = $0 { log.add(event) } } }
        defer { task.cancel() }
        try await Task.sleep(nanoseconds: 1_000_000_000)

        let filament = try await Contract.makeFilament(client)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        let used = try await client.use(spool.id, .weight(12.5))
        try await client.deleteSpool(spool.id)

        await waitUntil { log.spoolEvents(spool.id).count >= 3 }
        await live.stop()
        await task.value

        let seen = log.spoolEvents(spool.id)
        #expect(seen.map(\.0) == [.added, .updated, .deleted])
        if seen.count == 3 {
            #expect(seen[0].1.filament.id == filament.id)
            #expect(seen[1].1 == used)
            #expect(seen[2].1.id == spool.id)
        }
        #expect(log.events.contains { if case .filament(.added, let f) = $0 { return f.id == filament.id }; return false })
    }
}
