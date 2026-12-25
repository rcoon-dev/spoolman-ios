// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

@Suite struct ReweighPlanTests {
    let vendor = Vendor(id: 1, name: "V", emptySpoolWeight: 200)

    func spool(used: Double = 100, initial: Double? = nil, tare: Double? = nil, filamentWeight: Double? = 1000,
               vendor: Vendor? = nil) -> Spool {
        Spool(id: 3, filament: Filament(id: 1, vendor: vendor, weight: filamentWeight),
              initialWeight: initial, spoolWeight: tare, usedWeight: used)
    }

    func plan(_ spool: Spool, _ gross: Double) throws -> ReweighPlan {
        try ReweighPlan.make(spool: spool, grossWeight: gross).get()
    }

    @Test func usesTheDifference() throws {
        // Full gross 1200 with the vendor's 200 g tare; 100 used, so the scale should read 1100.
        let p = try plan(spool(vendor: vendor), 1050)
        #expect(p.tare == 200)
        #expect(p.outcome == .use(50))
        #expect(p.usedAfter == 150)
        #expect(p.remainingAfter == 850)
        #expect(p.summary == "Uses 50 g, leaves 850 g.")
        #expect(p.notice(spoolID: 3) == "Reweighed #3: 850 g left.")
    }

    @Test func spoolTareWinsOverVendor() throws {
        let p = try plan(spool(tare: 150, vendor: vendor), 1050)
        #expect(p.tare == 150)
        #expect(p.outcome == .use(0))
        #expect(p.summary == "No change: 900 g left.")
    }

    @Test func heavierButNotFullAddsBack() throws {
        let p = try plan(spool(used: 300, vendor: vendor), 1000)
        #expect(p.outcome == .use(-100))
        #expect(p.usedAfter == 200)
        #expect(p.summary == "Adds back 100 g, leaves 800 g.")
    }

    @Test func heavierThanFullResetsInitial() throws {
        let p = try plan(spool(vendor: vendor), 1310)
        #expect(p.outcome == .resetInitial(1110))
        #expect(p.usedAfter == 0)
        #expect(p.remainingAfter == 1110)
        #expect(p.fallbackPatch.initialWeight == .set(1110))
        #expect(p.fallbackPatch.usedWeight == .set(0))
    }

    @Test func belowTareUsesTheRest() throws {
        // Spoolman's check compares full gross minus the use with the tare.
        let p = try plan(spool(vendor: vendor), 50)
        #expect(p.outcome == .use(900))
        #expect(p.usedAfter == 1000)
        #expect(p.remainingAfter == 0)
    }

    @Test func unknownTareCountsAsZero() throws {
        let p = try plan(spool(), 700)
        #expect(!p.tareIsKnown)
        #expect(p.outcome == .use(200))
        #expect(p.fallbackPatch.usedWeight == .set(300))
    }

    @Test func noInitialWeight() {
        let result = ReweighPlan.make(spool: spool(filamentWeight: nil), grossWeight: 500)
        #expect(result == .failure(.invalid("Initial weight is not set. Edit the spool or its filament to add it.")))
        #expect(ReweighPlan.make(spool: spool(), grossWeight: -1)
                == .failure(.invalid("Enter what the scale reads, in grams.")))
    }

    static let spoolJSON = #"{"id":3,"registered":"2026-12-08T10:00:00Z","filament":{"id":1,"registered":"2026-12-08T10:00:00Z","density":1.24,"diameter":1.75,"weight":1000,"extra":{}},"used_weight":300,"used_length":0,"archived":false,"extra":{}}"#

    @Test func oldServersGetAPatch() async throws {
        let stub = StubServer { seen in
            seen.method == "PATCH" ? .json(200, Self.spoolJSON) : .json(404, #"{"detail":"Not Found"}"#)
        }
        _ = try await stub.client().reweigh(spool(), grossWeight: 700, features: ServerFeatures(version: "0.16.3"))
        #expect(stub.requests.map(\.method) == ["PATCH"])
        #expect(String(decoding: stub.requests[0].body, as: UTF8.self) == #"{"used_weight":300}"#)
    }

    @Test func newServersUseMeasure() async throws {
        let stub = StubServer { _ in .json(200, Self.spoolJSON) }
        _ = try await stub.client().reweigh(spool(), grossWeight: 700, features: ServerFeatures(version: "0.27.1"))
        #expect(stub.requests.map(\.target) == ["/api/v1/spool/3/measure"])
        #expect(stub.requests.map(\.method) == ["PUT"])
    }
}
