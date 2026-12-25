// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct SpoolFilterTests {
    let polymaker = Vendor(id: 1, name: "Polymaker")
    var spools: [Spool] {
        let pla = Filament(id: 1, name: "PolyTerra Charcoal", vendor: polymaker, material: "PLA", weight: 1000)
        let petg = Filament(id: 2, name: "Galaxy Black", material: "PETG", weight: 1000)
        return [
            Spool(id: 1, lastUsed: Date(timeIntervalSince1970: 100), filament: pla, remainingWeight: 800,
                  remainingLength: 268_000, location: "Shelf A"),
            Spool(id: 2, filament: petg, remainingWeight: 120, location: nil, lotNumber: "LOT-77"),
            Spool(id: 3, lastUsed: Date(timeIntervalSince1970: 300), filament: pla, remainingWeight: 0,
                  location: "Dry box", archived: true),
            Spool(id: 4, lastUsed: Date(timeIntervalSince1970: 200), filament: petg, remainingWeight: 500,
                  location: "Shelf A", comment: "Bought at Micro Center"),
        ]
    }

    @Test func hidesArchivedByDefault() {
        #expect(SpoolFilter().apply(spools).map(\.id) == [4, 2, 1])
        #expect(SpoolFilter(showArchived: true).apply(spools).map(\.id) == [4, 3, 2, 1])
    }

    @Test func searchMatchesAllWordsAcrossFields() {
        #expect(SpoolFilter(search: "poly charcoal").apply(spools).map(\.id) == [1])
        #expect(SpoolFilter(search: "lot-77").apply(spools).map(\.id) == [2])
        #expect(SpoolFilter(search: "micro").apply(spools).map(\.id) == [4])
        #expect(SpoolFilter(search: "#4").apply(spools).map(\.id) == [4])
        #expect(SpoolFilter(search: "shelf petg").apply(spools).map(\.id) == [4])
        #expect(SpoolFilter(search: "nylon").apply(spools).isEmpty)
        #expect(SpoolFilter(search: "   ").apply(spools).count == 3)
    }

    @Test func materialAndLocation() {
        #expect(SpoolFilter(material: "pla").apply(spools).map(\.id) == [1])
        #expect(SpoolFilter(location: "Shelf A").apply(spools).map(\.id) == [4, 1])
        #expect(SpoolFilter(location: "").apply(spools).map(\.id) == [2])
        #expect(SpoolFilter(vendor: "polymaker").apply(spools).map(\.id) == [1])
        #expect(SpoolFilter(vendor: "nope").apply(spools).isEmpty)
        #expect(SpoolFilter(material: "PLA").isFiltering)
        #expect(SpoolFilter(vendor: "Polymaker").isFiltering)
        #expect(!SpoolFilter(showArchived: true).isFiltering)
    }

    @Test func sorts() {
        let all = SpoolFilter(showArchived: true)
        func order(_ sort: SpoolSort) -> [Int] {
            var filter = all
            filter.sort = sort
            return filter.apply(spools).map(\.id)
        }
        #expect(order(.newest) == [4, 3, 2, 1])
        #expect(order(.lastUsed) == [3, 4, 1, 2])
        #expect(order(.leastRemaining) == [3, 2, 4, 1])
        #expect(order(.name) == [4, 2, 3, 1])
        #expect(order(.location) == [3, 4, 1, 2])
    }

    @Test func names() {
        #expect(spools[0].filament.displayName == "Polymaker - PolyTerra Charcoal")
        #expect(spools[1].filament.displayName == "Galaxy Black")
        #expect(Filament(id: 9, vendor: polymaker).displayName == "Polymaker")
        #expect(Filament(id: 9).displayName == "Filament #9")
        #expect(spools[0].title == "#1 Polymaker - PolyTerra Charcoal")
        #expect(spools[0].filament.materialSummary == "PLA · 1.75 mm")
    }

    @Test func totals() {
        let totals = SpoolTotals(SpoolFilter().apply(spools))
        #expect(totals.count == 3)
        #expect(totals.remainingWeight == 1420)
        #expect(totals.summary == "3 spools, 1.4 kg left")
        #expect(SpoolTotals([spools[1]]).summary == "1 spool, 120 g left")
    }
}
