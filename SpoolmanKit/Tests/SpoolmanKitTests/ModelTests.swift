// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

struct ModelTests {
    @Test func decodesSpoolWithNestedFilamentAndVendor() throws {
        let spool = try Fixture.decode(Spool.self, "spool")
        #expect(spool.id == 1)
        #expect(spool.filament.name == "PolyTerra Charcoal Black")
        #expect(spool.filament.vendor?.name == "Polymaker")
        #expect(spool.filament.vendor?.emptySpoolWeight == 140)
        #expect(spool.filament.material == "PLA")
        #expect(spool.filament.density == 1.24)
        #expect(spool.filament.settingsExtruderTemp == 210)
        #expect(spool.filament.colorHex == "2B2B2B")
        #expect(spool.remainingWeight == 860)
        #expect(spool.initialWeight == 1000)
        #expect(spool.spoolWeight == 140)
        #expect(spool.location == "Shelf A")
        #expect(spool.lotNumber == "LOT-2026-11")
        #expect(spool.archived == false)
        #expect(spool.firstUsed != nil)
        #expect(spool.extra["nozzle"] == "\"0.4 hardened\"")
        #expect(spool.extra["dried"] == "true")
    }

    @Test func registeredIsUTC() throws {
        let spool = try Fixture.decode(Spool.self, "spool")
        #expect(SpoolmanDate.format(spool.registered).hasSuffix("Z"))
        #expect(spool.registered.timeIntervalSince1970 > 1_700_000_000)
    }

    @Test func decodesLists() throws {
        let spools = try Fixture.decode([Spool].self, "spools")
        let all = try Fixture.decode([Spool].self, "spools_all")
        #expect(spools.count == 3)
        #expect(all.count == 4)
        #expect(all.contains { $0.archived })
        #expect(!spools.contains { $0.archived })
        #expect(try Fixture.decode([Filament].self, "filaments").count == 3)
        #expect(try Fixture.decode([Vendor].self, "vendors").map(\.name) == ["Polymaker", "Prusament"])
    }

    @Test func multiColourFilament() throws {
        let filaments = try Fixture.decode([Filament].self, "filaments")
        let rainbow = try #require(filaments.first { $0.name == "Rainbow Silk" })
        #expect(rainbow.vendor == nil)
        #expect(rainbow.multiColorDirection == .longitudinal)
        #expect(rainbow.colors == ["FF0000", "00FF00", "0000FF"])
    }

    @Test func useAndMeasureResponsesOmitNulls() throws {
        // /use and /measure drop null fields instead of sending null.
        let used = try Fixture.decode(Spool.self, "spool_use_weight")
        #expect(abs(used.usedWeight - 12.5) < 0.0001)
        let byLength = try Fixture.decode(Spool.self, "spool_use_length")
        #expect(byLength.usedWeight > used.usedWeight)
        let measured = try Fixture.decode(Spool.self, "spool_measure")
        #expect(abs((measured.remainingWeight ?? 0) - 860) < 0.0001)
    }

    @Test func archivedAndPatched() throws {
        #expect(try Fixture.decode(Spool.self, "spool_archived").archived)
        let patched = try Fixture.decode(Spool.self, "spool_patched")
        #expect(patched.location == "Dry box 2")
        #expect(patched.comment == "Moved")
        #expect(patched.price == 24.5)
    }

    @Test func remainingFractionAndGross() throws {
        let spool = try Fixture.decode(Spool.self, "spool")
        #expect(spool.remainingFraction == 0.86)
        #expect(spool.expectedGrossWeight == 1000)
        let noWeight = Spool(id: 9, filament: Filament(id: 1))
        #expect(noWeight.remainingFraction == nil)
        #expect(noWeight.effectiveSpoolWeight == nil)
    }

    @Test func effectiveSpoolWeightFallsBackToFilamentThenVendor() {
        let vendor = Vendor(id: 1, name: "V", emptySpoolWeight: 200)
        var filament = Filament(id: 1, vendor: vendor, weight: 1000)
        var spool = Spool(id: 1, filament: filament)
        #expect(spool.effectiveSpoolWeight == 200)
        filament.spoolWeight = 150
        spool.filament = filament
        #expect(spool.effectiveSpoolWeight == 150)
        spool.spoolWeight = 0
        #expect(spool.effectiveSpoolWeight == 0)
        #expect(spool.effectiveInitialWeight == 1000)
        spool.initialWeight = 750
        #expect(spool.effectiveInitialWeight == 750)
    }

    @Test func infoHealthAndSettings() throws {
        let info = try Fixture.decode(ServerInfo.self, "info")
        #expect(info.version == "0.27.1")
        #expect(info.dbType == "sqlite")
        #expect(info.databaseName == "SQLite")
        #expect(info.updateAvailable == false)
        #expect(try Fixture.decode(HealthCheck.self, "health").isHealthy)
        let currency = try Fixture.decode(SettingResponse.self, "setting_currency")
        #expect(currency.stringValue == "EUR")
        #expect(currency.isSet == false)
    }

    @Test func extraFields() throws {
        let fields = try Fixture.decode([ExtraField].self, "fields_spool")
        #expect(fields.map(\.key) == ["nozzle", "dried"])
        #expect(fields[1].fieldType == .boolean)
        let spool = try Fixture.decode(Spool.self, "spool")
        #expect(ExtraValue.display(spool.extra["nozzle"]!, field: fields[0]) == "0.4 hardened")
        #expect(ExtraValue.display(spool.extra["dried"]!, field: fields[1]) == "Yes")
        let range = ExtraField(key: "t", name: "T", unit: "°C", fieldType: .integerRange)
        #expect(ExtraValue.display("[200, 220]", field: range) == "200 – 220 °C")
        #expect(ExtraValue.display("not json") == "not json")
        #expect(ExtraValue.display("[\"PLA\",\"PETG\"]") == "PLA, PETG")
    }

    @Test func unknownEnumValuesStillDecode() throws {
        let json = #"{"id":1,"registered":"2026-01-01T00:00:00","density":1.2,"diameter":2.85,"multi_color_direction":"spiral","extra":{}}"#
        let filament = try JSONDecoder().decode(Filament.self, from: Data(json.utf8))
        #expect(filament.multiColorDirection?.rawValue == "spiral")
        #expect(filament.diameter == 2.85)
        let field = try JSONDecoder().decode(ExtraField.self, from: Data(#"{"key":"k","name":"K","field_type":"colour","entity_type":"spool"}"#.utf8))
        #expect(field.fieldType.rawValue == "colour")
    }

    @Test func errorBodies() throws {
        #expect(try Fixture.decode(APIErrorBody.self, "error_404").summary == "No spool with ID 999999 found.")
        #expect(try Fixture.decode(APIErrorBody.self, "error_use_both").summary
                == "Only specify either use_weight or use_length.")
        #expect(try Fixture.decode(APIErrorBody.self, "error_422").summary == "filament_id: Field required")
        #expect(try Fixture.decode(APIErrorBody.self, "error_filament_in_use").summary?
            .hasPrefix("Failed to delete filament") == true)
        let plain = try JSONDecoder().decode(APIErrorBody.self, from: Data(#"{"detail":"Not Found"}"#.utf8))
        #expect(plain.summary == "Not Found")
    }

    @Test func suggestionLists() throws {
        #expect(try Fixture.decode([String].self, "materials").sorted() == ["PETG", "PLA"])
        #expect(Set(try Fixture.decode([String].self, "locations")) == ["Shelf A", "Dry box 2"])
        #expect(try Fixture.decode([String].self, "lot_numbers") == ["LOT-2026-11"])
    }
}

struct RequestEncodingTests {
    @Test func spoolCreateUsesSpoolmanKeys() throws {
        let body = try Fixture.object(SpoolCreate(filamentID: 3, spoolWeight: 80, remainingWeight: 420,
                                                  location: "Shelf", lotNumber: "L1"))
        #expect(body["filament_id"] as? Int == 3)
        #expect(body["remaining_weight"] as? Double == 420)
        #expect(body["lot_nr"] as? String == "L1")
        #expect(body["used_weight"] == nil)
        #expect(body["archived"] as? Bool == false)
    }

    @Test func patchSendsOnlyChangedFieldsAndNullForClear() throws {
        var patch = SpoolPatch()
        #expect(patch.isEmpty)
        patch.location = .set("Dry box")
        patch.comment = .clear
        let data = try JSONEncoder().encode(patch)
        let text = String(decoding: data, as: UTF8.self)
        let body = try Fixture.object(patch)
        #expect(body.count == 2)
        #expect(body["location"] as? String == "Dry box")
        #expect(text.contains("\"comment\":null"))
        #expect(try Fixture.object(SpoolPatch.archive(true))["archived"] as? Bool == true)
    }

    @Test func useEncodesExactlyOneField() throws {
        #expect(try Fixture.object(SpoolUse.weight(12.5)) as NSDictionary == ["use_weight": 12.5])
        #expect(try Fixture.object(SpoolUse.length(1000)) as NSDictionary == ["use_length": 1000])
        #expect(try Fixture.object(SpoolMeasure(weight: 990)) as NSDictionary == ["weight": 990])
    }

    @Test func filamentAndVendorCreate() throws {
        let filament = try Fixture.object(FilamentCreate(name: "X", vendorID: 2, material: "PLA",
                                                         density: 1.24, diameter: 1.75, colorHex: "FF0000"))
        #expect(filament["vendor_id"] as? Int == 2)
        #expect(filament["color_hex"] as? String == "FF0000")
        let vendor = try Fixture.object(VendorCreate(name: "Acme", emptySpoolWeight: 180))
        #expect(vendor["empty_spool_weight"] as? Double == 180)
    }
}

struct HexColorTests {
    @Test func normalizes() {
        #expect(HexColor.normalize("#ff8800") == "FF8800")
        #expect(HexColor.normalize("ff880080") == "FF880080")
        #expect(HexColor.normalize("f80") == nil)
        #expect(HexColor.normalize("zzzzzz") == nil)
    }

    @Test func components() throws {
        let c = try #require(HexColor.components("FF000080"))
        #expect(c.red == 1 && c.green == 0 && c.blue == 0)
        #expect(abs(c.alpha - 0.502) < 0.01)
        #expect((HexColor.luminance("FFFFFF") ?? 0) > 0.99)
        #expect((HexColor.luminance("000000") ?? 1) < 0.01)
    }
}

struct DateTests {
    @Test func parsesSpoolmanForms() {
        let z = SpoolmanDate.parse("2026-12-09T03:09:06Z")
        #expect(z == SpoolmanDate.parse("2026-12-09T03:09:06"))
        #expect(z == SpoolmanDate.parse("2026-12-09T03:09:06+00:00"))
        #expect(SpoolmanDate.parse("2026-12-09T03:09:06.500Z")! > z!)
        #expect(SpoolmanDate.parse("") == nil)
        #expect(SpoolmanDate.format(z!) == "2026-12-09T03:09:06Z")
    }
}
