// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct ExtraFieldsDraftTests {
    static let fields: [ExtraField] = [
        ExtraField(key: "note", name: "Note", order: 3, fieldType: .text),
        ExtraField(key: "count", name: "Count", order: 1, fieldType: .integer, defaultValue: "4"),
        ExtraField(key: "nozzle", name: "Nozzle", order: 2, unit: "mm", fieldType: .float),
        ExtraField(key: "temp", name: "Temp", order: 4, unit: "°C", fieldType: .integerRange),
        ExtraField(key: "span", name: "Span", order: 5, fieldType: .floatRange),
        ExtraField(key: "dried_at", name: "Dried at", order: 6, fieldType: .datetime),
        ExtraField(key: "dried", name: "Dried", order: 7, fieldType: .boolean),
        ExtraField(key: "finish", name: "Finish", order: 8, fieldType: .choice,
                   choices: ["matte", "gloss"], multiChoice: false),
        ExtraField(key: "tags", name: "Tags", order: 9, fieldType: .choice,
                   choices: ["a", "b", "c"], multiChoice: true),
    ]

    @Test func ordersByOrderThenServerOrder() {
        let fields = [
            ExtraField(key: "b", name: "B", order: 1, fieldType: .text),
            ExtraField(key: "c", name: "C", order: 0, fieldType: .text),
            ExtraField(key: "a", name: "A", order: 1, fieldType: .text),
        ]
        #expect(ExtraField.sorted(fields).map(\.key) == ["c", "b", "a"])
        let draft = ExtraFieldsDraft(fields: Self.fields, mode: .create)
        #expect(draft.fields.map(\.key) == ["count", "nozzle", "note", "temp", "span", "dried_at",
                                             "dried", "finish", "tags"])
    }

    @Test func encodesEachTypeAsJSONString() throws {
        var draft = ExtraFieldsDraft(fields: Self.fields, mode: .create)
        #expect(draft["count"].text == "4")  // default
        draft["note"].text = "hello \"q\" / é"
        draft["nozzle"].text = "0,4"
        draft["temp"].low = "200"
        draft["temp"].high = "220"
        draft["span"].high = "1.5"
        draft["dried_at"].date = Date(timeIntervalSince1970: 1_767_000_000)
        draft["dried"].flag = false
        draft["finish"].text = "matte"
        draft["tags"].selection = ["c", "a"]
        let values = try #require(try draft.createValues())
        #expect(values["note"] == #""hello \"q\" / é""#)
        #expect(values["count"] == "4")
        #expect(values["nozzle"] == "0.4")
        #expect(values["temp"] == "[200,220]")
        #expect(values["span"] == "[null,1.5]")
        #expect(values["dried_at"] == #""\#(SpoolmanDate.format(Date(timeIntervalSince1970: 1_767_000_000)))""#)
        #expect(values["dried"] == "false")
        #expect(values["finish"] == #""matte""#)
        #expect(values["tags"] == #"["a","c"]"#)
    }

    @Test func createSendsNothingWhenEmpty() throws {
        let fields = Self.fields.filter { $0.key != "count" }
        let draft = ExtraFieldsDraft(fields: fields, mode: .create)
        #expect(try draft.createValues() == nil)
        #expect(draft.problems.isEmpty)
    }

    @Test func reportsInvalidEntries() {
        var draft = ExtraFieldsDraft(fields: Self.fields, mode: .create)
        draft["count"].text = "1.5"
        draft["nozzle"].text = "wide"
        draft["temp"].low = "2.5"
        draft["finish"].text = "satin"
        let problems = draft.problems
        #expect(problems.contains("Count must be a whole number."))
        #expect(problems.contains("Nozzle must be a number."))
        #expect(problems.contains("Temp must be whole numbers."))
        #expect(problems.contains { $0.hasPrefix("Finish:") })
        #expect(throws: DraftError.self) { try draft.createValues() }
    }

    @Test func rejectsReversedRange() {
        var draft = ExtraFieldsDraft(fields: Self.fields, mode: .create)
        draft["span"].low = "3"
        draft["span"].high = "1"
        #expect(draft.problems == ["Span: the start is above the end."])
    }

    @Test func negativeNumbersAreAllowed() throws {
        var draft = ExtraFieldsDraft(fields: Self.fields, mode: .create)
        draft["count"].text = "-3"
        draft["nozzle"].text = "-0.25"
        let values = try #require(try draft.createValues())
        #expect(values["count"] == "-3")
        #expect(values["nozzle"] == "-0.25")
    }

    @Test func editLoadsStoredValuesAndSendsOnlyChanges() throws {
        let stored = [
            "note": #""old""#, "count": "7", "temp": "[200, 220]", "dried": "true",
            "tags": #"["b"]"#, "finish": #""gloss""#,
        ]
        var draft = ExtraFieldsDraft(fields: Self.fields, values: stored, mode: .edit)
        #expect(draft["note"].text == "old")
        #expect(draft["count"].text == "7")
        #expect(draft["temp"].low == "200")
        #expect(draft["temp"].high == "220")
        #expect(draft["dried"].flag == true)
        #expect(draft["tags"].selection == ["b"])
        #expect(draft["finish"].text == "gloss")
        #expect(try draft.changes() == nil)
        #expect(!draft.hasChanges)

        draft["note"].text = "new"
        draft["count"].text = ""          // cleared
        draft["dried"].flag = nil         // cleared
        draft["tags"].selection = ["b", "a"]
        let changes = try #require(try draft.changes())
        #expect(changes == ["note": .set(#""new""#), "count": .clear, "dried": .clear,
                            "tags": .set(#"["a","b"]"#)])
        #expect(draft.hasChanges)
    }

    @Test func editKeepsUnknownTypesAndUndefinedValues() throws {
        let fields = Self.fields + [ExtraField(key: "future", name: "Future", order: 10,
                                               fieldType: ExtraFieldType(rawValue: "colour"))]
        var draft = ExtraFieldsDraft(fields: fields, values: ["future": #""x""#, "gone": "1"], mode: .edit)
        draft["future"].text = "changed"
        #expect(try draft.changes() == nil)
        #expect(draft.undefinedValues.map(\.key) == ["gone"])
    }

    @Test func editKeepsAStoredChoiceNoLongerListed() throws {
        var draft = ExtraFieldsDraft(fields: Self.fields, values: ["finish": #""satin""#], mode: .edit)
        #expect(draft.problems.isEmpty)
        draft["note"].text = "x"
        let changes = try #require(try draft.changes())
        #expect(changes == ["note": .set(#""x""#)])
    }

    @Test func updateFieldsKeepsEntries() {
        var draft = ExtraFieldsDraft(fields: [], values: ["note": #""stored""#], mode: .edit)
        draft.update(fields: Self.fields)
        #expect(draft["note"].text == "stored")
        draft["note"].text = "typed"
        draft.update(fields: Self.fields)
        #expect(draft["note"].text == "typed")
    }

    @Test func patchEncodesClearedExtraAsNull() throws {
        var patch = SpoolPatch()
        patch.extra = .set(["note": .set(#""hi""#), "count": .clear])
        let data = try JSONEncoder().encode(patch)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let extra = try #require(json["extra"] as? [String: Any])
        #expect(extra["note"] as? String == #""hi""#)
        #expect(extra["count"] is NSNull)
        #expect(json.count == 1)

        let body = try JSONEncoder().encode(ExtraPatch(["a": .clear]))
        #expect(String(decoding: body, as: UTF8.self) == #"{"extra":{"a":null}}"#)
    }

    @Test func createBodiesCarryExtra() throws {
        var vendor = VendorCreate(name: "Acme", extra: ["v": "1"])
        vendor.extra = ["v": "1"]
        let vendorJSON = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(vendor)) as? [String: Any])
        #expect((vendorJSON["extra"] as? [String: String]) == ["v": "1"])
        let filament = FilamentCreate(density: 1.24, diameter: 1.75, extra: ["f": #""x""#])
        let filamentJSON = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(filament)) as? [String: Any])
        #expect((filamentJSON["extra"] as? [String: String]) == ["f": #""x""#])
    }

    @Test func draftsPutExtraIntoRequests() throws {
        var spool = SpoolDraft(filament: .existing(1))
        spool.extra = ExtraFieldsDraft(fields: Self.fields, mode: .create)
        spool.extra["note"].text = "n"
        let request = try spool.request(filamentID: 1)
        #expect(request.extra?["note"] == #""n""#)
        #expect(request.extra?["count"] == "4")

        var edit = SpoolEditDraft(try JSONDecoder().decode(Spool.self, from: Data(Self.spoolJSON.utf8)),
                                  extraFields: Self.fields)
        #expect(!edit.hasChanges)
        edit.extra["dried"].flag = true
        let patch = try edit.patch()
        #expect(patch.extra == PatchField<[String: ExtraChange]>.set(["dried": .set("true")]))
    }

    @Test func displayRowsFollowFieldOrder() {
        let rows = ExtraValue.rows(extra: ["note": #""n""#, "count": "2", "zz": "true", "dried": "false"],
                                   fields: Self.fields)
        #expect(rows.map(\.key) == ["count", "note", "dried", "zz"])
        #expect(rows.map(\.value) == ["2", "n", "No", "Yes"])
    }

    static let spoolJSON = #"{"id":21,"registered":"2026-12-08T10:00:00Z","filament":{"id":9,"registered":"2026-12-08T10:00:00Z","density":1.24,"diameter":1.75,"weight":1000,"extra":{}},"remaining_weight":1000,"initial_weight":1000,"used_weight":0,"used_length":0,"archived":false,"extra":{"count":"7"}}"#
}
