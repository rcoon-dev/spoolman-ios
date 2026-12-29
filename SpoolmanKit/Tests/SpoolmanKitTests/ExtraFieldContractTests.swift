// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

extension Contract {
    /// Defines an extra field on the entity type (POST /field/{entity}/{key}), with the full definition.
    static func defineField(_ entity: String, _ key: String, _ parameters: [String: Any]) async throws {
        let address = try ServerAddress(url ?? "")
        var request = URLRequest(url: address.url(["field", entity, key]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 { Issue.record("defining \(entity).\(key) failed with \(status)") }
    }

    /// One definition of every extra field type, keyed xf_<type>, for the entity type.
    static func defineEveryType(on entity: String) async throws -> [ExtraField] {
        try await defineField(entity, "xf_text", ["name": "Text", "order": 1, "field_type": "text",
                                                  "default_value": #""from default""#])
        try await defineField(entity, "xf_int", ["name": "Int", "order": 2, "field_type": "integer",
                                                 "unit": "pcs"])
        try await defineField(entity, "xf_float", ["name": "Float", "order": 3, "field_type": "float",
                                                   "unit": "mm"])
        try await defineField(entity, "xf_irange", ["name": "Int range", "order": 4,
                                                    "field_type": "integer_range", "unit": "°C"])
        try await defineField(entity, "xf_frange", ["name": "Float range", "order": 5,
                                                    "field_type": "float_range"])
        try await defineField(entity, "xf_date", ["name": "Date", "order": 6, "field_type": "datetime"])
        try await defineField(entity, "xf_bool", ["name": "Bool", "order": 7, "field_type": "boolean"])
        try await defineField(entity, "xf_choice", ["name": "Choice", "order": 8, "field_type": "choice",
                                                    "choices": ["matte", "gloss"], "multi_choice": false])
        try await defineField(entity, "xf_multi", ["name": "Multi", "order": 9, "field_type": "choice",
                                                   "choices": ["a", "b", "c"], "multi_choice": true])
        return try await client().extraFields(entity)
    }

    /// Fills a create draft of every type with known values.
    static func fill(_ draft: inout ExtraFieldsDraft) {
        draft["xf_text"].text = "hello \"quoted\""
        draft["xf_int"].text = "42"
        draft["xf_float"].text = "0.4"
        draft["xf_irange"].low = "200"
        draft["xf_irange"].high = "220"
        draft["xf_frange"].low = "1.5"
        draft["xf_date"].date = Date(timeIntervalSince1970: 1_767_000_000)
        draft["xf_bool"].flag = true
        draft["xf_choice"].text = "matte"
        draft["xf_multi"].selection = ["c", "a"]
    }

    static let filledDate = #""\#(SpoolmanDate.format(Date(timeIntervalSince1970: 1_767_000_000)))""#

    /// Checks the stored values of a filled draft, as the server returns them.
    static func expectFilled(_ extra: [String: String]) {
        #expect(ExtraValue.decode(extra["xf_text"] ?? "") == .string("hello \"quoted\""))
        #expect(extra["xf_int"] == "42")
        #expect(ExtraValue.decode(extra["xf_float"] ?? "") == .number(0.4))
        #expect(ExtraValue.decode(extra["xf_irange"] ?? "") == .array([.number(200), .number(220)]))
        #expect(ExtraValue.decode(extra["xf_frange"] ?? "") == .array([.number(1.5), .null]))
        #expect(extra["xf_date"] == filledDate)
        #expect(extra["xf_bool"] == "true")
        #expect(extra["xf_choice"] == #""matte""#)
        #expect(ExtraValue.decode(extra["xf_multi"] ?? "") == .array([.string("a"), .string("c")]))
    }
}

@Suite(.serialized, .enabled(if: Contract.enabled))
struct ExtraFieldContractTests {
    @Test func fieldDefinitionsOfEveryTypeDecode() async throws {
        for entity in ["spool", "filament", "vendor"] {
            let fields = try await Contract.defineEveryType(on: entity)
            let ours = ExtraField.sorted(fields.filter { $0.key.hasPrefix("xf_") })
            #expect(ours.map(\.key) == ["xf_text", "xf_int", "xf_float", "xf_irange", "xf_frange",
                                         "xf_date", "xf_bool", "xf_choice", "xf_multi"])
            #expect(ours.map(\.fieldType) == [.text, .integer, .float, .integerRange, .floatRange,
                                               .datetime, .boolean, .choice, .choice])
            #expect(ours.allSatisfy { $0.entityType == entity })
            #expect(ours[0].defaultValue == #""from default""#)
            #expect(ours[1].unit == "pcs")
            #expect(ours[7].choices == ["matte", "gloss"])
            #expect(ours[7].multiChoice == false)
            #expect(ours[8].multiChoice == true)
        }
    }

    @Test func spoolExtraFieldsRoundTripThroughDrafts() async throws {
        let client = try Contract.client()
        let fields = try await Contract.defineEveryType(on: "spool")
        let filament = try await Contract.makeFilament(client)

        // Create: defaults are prefilled, and the draft's values are stored as sent.
        var draft = SpoolDraft(filament: .existing(filament.id))
        draft.extra = ExtraFieldsDraft(fields: fields.filter { $0.key.hasPrefix("xf_") }, mode: .create)
        #expect(draft.extra["xf_text"].text == "from default")
        Contract.fill(&draft.extra)
        let created = try await client.createSpool(try draft.request(filamentID: filament.id))
        let spool = try await client.spool(created.id)
        Contract.expectFilled(spool.extra)

        // A default left alone is stored too.
        var defaults = SpoolDraft(filament: .existing(filament.id))
        defaults.extra = ExtraFieldsDraft(fields: fields.filter { $0.key.hasPrefix("xf_") }, mode: .create)
        let withDefault = try await client.createSpool(try defaults.request(filamentID: filament.id))
        #expect(withDefault.extra["xf_text"] == #""from default""#)

        // Edit: change some, clear some, leave the rest; untouched keys survive.
        var edit = SpoolEditDraft(spool, extraFields: fields.filter { $0.key.hasPrefix("xf_") })
        #expect(!edit.hasChanges)
        edit.extra["xf_int"].text = "-7"
        edit.extra["xf_bool"].flag = false
        edit.extra["xf_multi"].selection = []
        edit.extra["xf_frange"].low = ""
        edit.extra["xf_frange"].high = "2.5"
        edit.location = "Shelf"
        let patched = try await client.updateSpool(spool.id, try edit.patch())
        let read = try await client.spool(patched.id)
        #expect(read.extra["xf_int"] == "-7")
        #expect(read.extra["xf_bool"] == "false")
        #expect(read.extra["xf_multi"] == nil)
        #expect(ExtraValue.decode(read.extra["xf_frange"] ?? "") == .array([.null, .number(2.5)]))
        #expect(ExtraValue.decode(read.extra["xf_text"] ?? "") == .string("hello \"quoted\""))
        #expect(read.extra["xf_choice"] == #""matte""#)
        #expect(read.location == "Shelf")

        // The server refuses a value of the wrong type, and an unknown choice.
        await #expect(throws: SpoolmanError.self) {
            var patch = SpoolPatch()
            patch.extra = .set(["xf_int": .set(#""text""#)])
            _ = try await client.updateSpool(spool.id, patch)
        }
        await #expect(throws: SpoolmanError.self) {
            var patch = SpoolPatch()
            patch.extra = .set(["xf_choice": .set(#""satin""#)])
            _ = try await client.updateSpool(spool.id, patch)
        }
        try await client.deleteSpool(spool.id)
        try await client.deleteSpool(withDefault.id)
    }

    @Test func filamentAndVendorExtraFieldsRoundTrip() async throws {
        let client = try Contract.client()
        let filamentFields = try await Contract.defineEveryType(on: "filament").filter { $0.key.hasPrefix("xf_") }
        let vendorFields = try await Contract.defineEveryType(on: "vendor").filter { $0.key.hasPrefix("xf_") }

        var spoolDraft = SpoolDraft()
        var filamentDraft = FilamentDraft()
        filamentDraft.name = "Extra \(Contract.tag())"
        filamentDraft.material = "PLA"
        filamentDraft.vendor = .new("Extra vendor \(Contract.tag())")
        filamentDraft.extra = ExtraFieldsDraft(fields: filamentFields, mode: .create)
        filamentDraft.vendorExtra = ExtraFieldsDraft(fields: vendorFields, mode: .create)
        Contract.fill(&filamentDraft.extra)
        Contract.fill(&filamentDraft.vendorExtra)
        spoolDraft.filament = .new(filamentDraft)
        let result = try await SpoolCreation.run(spoolDraft, client: client)
        let filament = try #require(result.filament)
        let vendor = try #require(result.vendor)
        Contract.expectFilled(try await client.filament(filament.id).extra)
        Contract.expectFilled(try await client.vendor(vendor.id).extra)

        // Edit the filament's and the vendor's extra fields.
        var filamentEdit = ExtraFieldsDraft(fields: filamentFields, values: filament.extra, mode: .edit)
        #expect(!filamentEdit.hasChanges)
        filamentEdit["xf_choice"].text = "gloss"
        filamentEdit["xf_date"].date = nil
        let filamentChanges = try #require(try filamentEdit.changes())
        let updatedFilament = try await client.updateFilament(filament.id, extra: filamentChanges)
        #expect(updatedFilament.extra["xf_choice"] == #""gloss""#)
        #expect(updatedFilament.extra["xf_date"] == nil)
        #expect(updatedFilament.extra["xf_int"] == "42")

        var vendorEdit = ExtraFieldsDraft(fields: vendorFields, values: vendor.extra, mode: .edit)
        vendorEdit["xf_text"].text = ""
        vendorEdit["xf_irange"].high = ""
        let vendorChanges = try #require(try vendorEdit.changes())
        let updatedVendor = try await client.updateVendor(vendor.id, extra: vendorChanges)
        #expect(updatedVendor.extra["xf_text"] == nil)
        #expect(ExtraValue.decode(updatedVendor.extra["xf_irange"] ?? "") == .array([.number(200), .null]))
        #expect(updatedVendor.extra["xf_bool"] == "true")
        #expect(updatedVendor.name == vendor.name)

        try await client.deleteSpool(result.spool.id)
    }
}
