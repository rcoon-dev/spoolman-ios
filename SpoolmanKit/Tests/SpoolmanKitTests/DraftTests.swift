// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

@Suite struct MaterialDefaultsTests {
    @Test func knownAndFuzzyMaterials() {
        #expect(MaterialDefaults.values(for: "petg")?.density == 1.27)
        #expect(MaterialDefaults.values(for: "PLA-CF")?.density == 1.24)
        #expect(MaterialDefaults.values(for: "Silk PLA+")?.density == 1.24)
        #expect(MaterialDefaults.values(for: "Nylon 12")?.density == 1.14)
        #expect(MaterialDefaults.values(for: "Unobtainium") == nil)
        #expect(MaterialDefaults.values(for: " ") == nil)
    }

    @Test func fillsBlanksOnly() {
        var draft = FilamentDraft()
        draft.material = "PETG"
        draft.applyMaterialDefaults()
        #expect(draft.density == "1.27")
        #expect(draft.extruderTemp == "240")
        #expect(draft.bedTemp == "80")
        draft.material = "PA"
        draft.applyMaterialDefaults(previous: "PETG")
        #expect(draft.density == "1.14")
        #expect(draft.extruderTemp == "265")
        draft.material = "PAHT"
        draft.applyMaterialDefaults(previous: "PA")
        #expect(draft.density == "")
        draft.density = "1.3"
        draft.material = "ABS"
        draft.applyMaterialDefaults(previous: "PAHT")
        #expect(draft.density == "1.3")
        #expect(draft.bedTemp == "100")
    }
}

@Suite struct FilamentDraftTests {
    @Test func buildsRequest() throws {
        var draft = FilamentDraft()
        draft.name = " Galaxy Black "
        draft.material = "PETG"
        draft.density = "1,27"
        draft.weight = "1000 g"
        draft.spoolWeight = "190"
        draft.colorHex = "#1a1a1a"
        draft.extruderTemp = "240"
        draft.vendor = .existing(4)
        #expect(draft.problems.isEmpty)
        let body = try draft.request(vendorID: nil)
        #expect(body.name == "Galaxy Black")
        #expect(body.vendorID == 4)
        #expect(body.density == 1.27)
        #expect(body.diameter == 1.75)
        #expect(body.weight == 1000)
        #expect(body.spoolWeight == 190)
        #expect(body.colorHex == "1A1A1A")
        #expect(body.settingsExtruderTemp == 240)
        #expect(body.settingsBedTemp == nil)
    }

    @Test func densityFallsBackToMaterial() throws {
        var draft = FilamentDraft()
        draft.material = "ABS"
        #expect(try draft.request(vendorID: nil).density == 1.04)
        draft.material = "Mystery"
        #expect(try draft.request(vendorID: nil).density == 1.24)
    }

    @Test func problems() {
        var draft = FilamentDraft()
        #expect(draft.problems == ["Enter a filament name or material."])
        draft.material = "PLA"
        draft.vendor = .new("  ")
        draft.colorHex = "orange"
        draft.diameter = "0"
        draft.extruderTemp = "210.5"
        draft.density = "abc"
        #expect(draft.problems == [
            "Enter the new vendor's name.", "Density is not a number.", "Diameter must be above 0.",
            "Nozzle temperature must be a whole number.", "Colour must be a hex code like FF8800.",
        ])
        #expect(throws: DraftError.invalid("Enter the new vendor's name.")) { try draft.request(vendorID: nil) }
    }
}

@Suite struct SpoolDraftTests {
    @Test func fullSpoolUsesFilamentWeights() throws {
        var draft = SpoolDraft(filament: .existing(3))
        draft.location = " Shelf A "
        draft.lotNumber = "L1"
        draft.price = "24.99"
        let body = try draft.request(filamentID: 3)
        #expect(body == SpoolCreate(filamentID: 3, price: 24.99, location: "Shelf A", lotNumber: "L1"))
        let json = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        #expect(!json.contains("remaining_weight"))
        #expect(!json.contains("initial_weight"))
    }

    @Test func remainingOrUsed() throws {
        var draft = SpoolDraft(filament: .existing(3))
        draft.startingAmount = .remaining
        draft.amount = "640"
        #expect(try draft.request(filamentID: 3, filamentWeight: 1000).remainingWeight == 640)
        #expect(try draft.request(filamentID: 3, filamentWeight: 1000).usedWeight == nil)
        draft.startingAmount = .used
        #expect(try draft.request(filamentID: 3).usedWeight == 640)
        #expect(try draft.request(filamentID: 3).remainingWeight == nil)
    }

    @Test func problems() {
        #expect(SpoolDraft().problems() == ["Choose a filament."])
        var draft = SpoolDraft(filament: .existing(3))
        draft.startingAmount = .remaining
        #expect(draft.problems(filamentWeight: 1000) == ["Enter the remaining weight."])
        draft.amount = "1200"
        #expect(draft.problems(filamentWeight: 1000) == ["Remaining weight is more than the spool holds (1 kg)."])
        draft.initialWeight = "1250"
        #expect(draft.problems(filamentWeight: 1000).isEmpty)
        draft.initialWeight = ""
        draft.amount = "500"
        #expect(draft.problems(filamentWeight: nil) == ["Set the initial weight so Spoolman can work out what was used."])
        draft.amount = "-5"
        #expect(draft.problems(filamentWeight: 1000) == ["Remaining weight can't be below 0."])
    }

    @Test func newFilamentProblemsComeFirst() {
        var draft = SpoolDraft(filament: .new(FilamentDraft()))
        draft.startingAmount = .remaining
        draft.amount = "1500"
        #expect(draft.problems() == ["Enter a filament name or material.",
                                     "Remaining weight is more than the spool holds (1 kg)."])
    }
}

@Suite struct SpoolCreationTests {
    static let vendorJSON = #"{"id":7,"registered":"2026-12-08T10:00:00Z","name":"Acme","extra":{}}"#
    static let filamentJSON = #"{"id":9,"registered":"2026-12-08T10:00:00Z","name":"Orange","vendor":\#(vendorJSON),"material":"PLA","density":1.24,"diameter":1.75,"weight":1000,"extra":{}}"#
    static let spoolJSON = #"{"id":21,"registered":"2026-12-08T10:00:00Z","filament":\#(filamentJSON),"remaining_weight":1000,"initial_weight":1000,"used_weight":0,"used_length":0,"archived":false,"extra":{}}"#

    @Test func createsVendorThenFilamentThenSpool() async throws {
        let stub = StubServer { seen in
            switch (seen.method, seen.target) {
            case ("POST", "/api/v1/vendor"): return .json(200, Self.vendorJSON)
            case ("POST", "/api/v1/filament"): return .json(200, Self.filamentJSON)
            case ("POST", "/api/v1/spool"): return .json(200, Self.spoolJSON)
            default: return .json(404, #"{"message":"no"}"#)
            }
        }
        var filament = FilamentDraft()
        filament.name = "Orange"
        filament.material = "PLA"
        filament.vendor = .new("Acme")
        let result = try await SpoolCreation.run(SpoolDraft(filament: .new(filament)), client: stub.client())
        #expect(result.spool.id == 21)
        #expect(result.filament?.id == 9)
        #expect(result.vendor?.id == 7)
        #expect(stub.requests.map(\.target) == ["/api/v1/vendor", "/api/v1/filament", "/api/v1/spool"])
        let filamentBody = String(decoding: stub.requests[1].body, as: UTF8.self)
        #expect(filamentBody.contains(#""vendor_id":7"#))
        #expect(String(decoding: stub.requests[2].body, as: UTF8.self).contains(#""filament_id":9"#))
    }

    @Test func spoolFailureKeepsFilament() async throws {
        let stub = StubServer { seen in
            switch seen.target {
            case "/api/v1/filament": return .json(200, Self.filamentJSON)
            default: return .json(400, #"{"message":"Nope."}"#)
            }
        }
        var filament = FilamentDraft()
        filament.name = "Orange"
        do {
            _ = try await SpoolCreation.run(SpoolDraft(filament: .new(filament)), client: stub.client())
            Issue.record("expected a failure")
        } catch let error as PartialCreation {
            #expect(error.filament.id == 9)
            #expect(error.localizedDescription.contains("was added, but the spool was not"))
        }
    }

    @Test func invalidDraftSendsNothing() async throws {
        let stub = StubServer { _ in .json(500, "{}") }
        await #expect(throws: DraftError.invalid("Choose a filament.")) {
            _ = try await SpoolCreation.run(SpoolDraft(), client: stub.client())
        }
        #expect(stub.requests.isEmpty)
    }
}
