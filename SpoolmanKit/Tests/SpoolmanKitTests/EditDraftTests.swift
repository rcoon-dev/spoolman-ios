// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct SpoolEditDraftTests {
    let spool = Spool(id: 5, filament: Filament(id: 2, weight: 1000), price: 20, remainingWeight: 750,
                      initialWeight: 1000, spoolWeight: nil, usedWeight: 250, location: "Shelf A",
                      lotNumber: nil, comment: "")

    func json(_ patch: SpoolPatch) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(patch), as: UTF8.self)
    }

    @Test func untouchedSendsNothing() throws {
        let draft = SpoolEditDraft(spool)
        #expect(draft.initialWeight == "1000")
        #expect(draft.usedWeight == "250")
        #expect(draft.spoolWeight == "")
        #expect(!draft.hasChanges)
        #expect(try json(draft.patch()) == "{}")
    }

    @Test func sendsOnlyChanges() throws {
        var draft = SpoolEditDraft(spool)
        draft.location = "Dry box"
        draft.spoolWeight = "190"
        draft.price = ""
        draft.lotNumber = "  "
        draft.comment = "Opened"
        draft.filamentID = 3
        draft.initialWeight = "1000.0"
        #expect(draft.hasChanges)
        #expect(try json(draft.patch())
                == #"{"comment":"Opened","filament_id":3,"location":"Dry box","price":null,"spool_weight":190}"#)
    }

    @Test func clearsEmptiedText() throws {
        var draft = SpoolEditDraft(spool)
        draft.location = ""
        draft.initialWeight = ""
        #expect(try json(draft.patch()) == #"{"initial_weight":null,"location":null}"#)
    }

    @Test func usedWeightAndProblems() throws {
        var draft = SpoolEditDraft(spool)
        draft.usedWeight = "300,5"
        #expect(try json(draft.patch()) == #"{"used_weight":300.5}"#)
        draft.usedWeight = ""
        #expect(draft.problems == ["Enter the used weight (0 for none)."])
        draft.usedWeight = "1100"
        #expect(draft.problems == ["Used weight is more than the spool holds (1 kg)."])
        draft.initialWeight = "1200"
        #expect(draft.problems.isEmpty)
        draft.price = "free"
        #expect(draft.problems == ["Price is not a number."])
        #expect(throws: DraftError.invalid("Price is not a number.")) { try draft.patch() }
    }
}
