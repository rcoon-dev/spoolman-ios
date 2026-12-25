// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct UseDraftTests {
    let spool = Spool(id: 4, filament: Filament(id: 1, density: 1.24, diameter: 1.75, weight: 1000),
                      remainingWeight: 800, usedWeight: 200)

    @Test func requests() {
        #expect(UseDraft(amount: "12,5").request == .weight(12.5))
        #expect(UseDraft(amount: "12.5", putBack: true).request == .weight(-12.5))
        #expect(UseDraft(amount: "3", unit: .metres).request == .length(3000))
        #expect(UseDraft(amount: "250", unit: .millimetres, putBack: true).request == .length(-250))
        #expect(UseDraft(amount: "").request == nil)
        #expect(UseDraft(amount: "-3").request == nil)
    }

    @Test func problems() {
        #expect(UseDraft().problem == "Enter an amount.")
        #expect(UseDraft(amount: "lots").problem == "That is not a number.")
        #expect(UseDraft(amount: "0").problem == "Enter an amount above 0. Use Put back to return filament.")
        #expect(UseDraft(amount: "5 g").problem == nil)
    }

    @Test func lengthPreviewUsesSpoolmanMaths() throws {
        // 1 m of 1.75 mm PLA at 1.24 g/cm³ is about 2.98 g.
        let preview = try #require(UseDraft(amount: "1", unit: .metres).preview(for: spool))
        #expect(abs(preview.grams - 2.9825) < 0.001)
        #expect(abs(preview.usedAfter - 202.9825) < 0.001)
        #expect(preview.summary == "Takes 3 g, leaves 797 g.")
    }

    @Test func weightPreviewAndFloor() throws {
        let take = try #require(UseDraft(amount: "50").preview(for: spool))
        #expect(take == UsePreview(grams: 50, usedAfter: 250, remainingAfter: 750))
        #expect(take.summary == "Takes 50 g, leaves 750 g.")
        let back = try #require(UseDraft(amount: "500", putBack: true).preview(for: spool))
        #expect(back.usedAfter == 0)
        #expect(back.remainingAfter == 1000)
        #expect(back.summary == "Puts back 500 g, leaves 1 kg.")
        let over = try #require(UseDraft(amount: "900").preview(for: spool))
        #expect(over.overdraws)
        #expect(over.summary == "Takes 900 g, more than is left (100 g over).")
    }

    @Test func notices() {
        #expect(UsePreview.notice(grams: 12.5, spoolID: 4) == "Used 12.5 g from #4.")
        #expect(UsePreview.notice(grams: -10, spoolID: 4) == "Put back 10 g on #4.")
    }
}
