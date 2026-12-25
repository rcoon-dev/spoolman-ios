// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

struct FormatTests {
    @Test func gramsLikeSpoolman() {
        #expect(SpoolmanFormat.grams(864) == "864")
        #expect(SpoolmanFormat.grams(864.54) == "864.5")
        #expect(SpoolmanFormat.grams(140.00000000000003) == "140")
    }

    @Test func weightAutoSwitchesAtOneKilogram() {
        #expect(SpoolmanFormat.weight(864) == "864 g")
        #expect(SpoolmanFormat.weight(999.4) == "999.4 g")
        // 999.99999999 rounds to 1000 before the unit is picked, like the web client.
        #expect(SpoolmanFormat.weight(999.99999999) == "1 kg")
        #expect(SpoolmanFormat.weight(1000) == "1 kg")
        // kg is floored, never rounded up.
        #expect(SpoolmanFormat.weight(1199) == "1.1 kg")
        #expect(SpoolmanFormat.weight(1250) == "1.2 kg")
        #expect(SpoolmanFormat.gramsWithUnit(1250) == "1250 g")
    }

    @Test func lengths() {
        #expect(SpoolmanFormat.length(288_343.9) == "288 m")
        #expect(SpoolmanFormat.length(4_500) == "4.5 m")
        #expect(SpoolmanFormat.millimetres(1000) == "1000 mm")
    }

    @Test func percentAndProperties() {
        #expect(SpoolmanFormat.percent(remaining: 860, initial: 1000) == 86)
        #expect(SpoolmanFormat.percent(remaining: 5, initial: 0) == 0)
        #expect(SpoolmanFormat.density(1.24) == "1.24 g/cm³")
        #expect(SpoolmanFormat.diameter(1.75) == "1.75 mm")
        #expect(SpoolmanFormat.diameter(2.85) == "2.85 mm")
        #expect(SpoolmanFormat.temperature(210) == "210 °C")
    }

    @Test func price() {
        let text = SpoolmanFormat.price(19.99, currency: "EUR", locale: Locale(identifier: "en_US"))
        #expect(text.contains("19.99"))
        #expect(text.contains("€"))
        #expect(SpoolmanFormat.price(5, currency: "USD", locale: Locale(identifier: "en_US")) == "$5.00")
    }

    @Test func parsesTypedNumbers() {
        #expect(SpoolmanFormat.parseNumber("12.5") == 12.5)
        #expect(SpoolmanFormat.parseNumber("12,5") == 12.5)
        #expect(SpoolmanFormat.parseNumber(" 1 000 g") == 1000)
        #expect(SpoolmanFormat.parseNumber("1,000.5") == 1000.5)
        #expect(SpoolmanFormat.parseNumber("-3") == -3)
        #expect(SpoolmanFormat.parseNumber("") == nil)
        #expect(SpoolmanFormat.parseNumber("abc") == nil)
    }

    @Test func filamentMathMatchesSpoolman() {
        // From the fixtures: 1000 mm of 1.75 mm PLA at 1.24 g/cm³ is about 2.98 g.
        let grams = FilamentMath.weight(fromLength: 1000, diameter: 1.75, density: 1.24)
        #expect(abs(grams - 2.9825) < 0.001)
        let back = FilamentMath.length(fromWeight: grams, diameter: 1.75, density: 1.24)
        #expect(abs(back - 1000) < 0.0001)
        // Spoolman's remaining_length for 860 g in the spool fixture.
        let length = FilamentMath.length(fromWeight: 860, diameter: 1.75, density: 1.24)
        #expect(abs(length - 288_343.9126984174) < 0.01)
        #expect(FilamentMath.length(fromWeight: 1, diameter: 0, density: 1) == 0)
    }

    @Test func useLengthFixtureAgreesWithMath() throws {
        let afterWeight = try Fixture.decode(Spool.self, "spool_use_weight")
        let afterLength = try Fixture.decode(Spool.self, "spool_use_length")
        let expected = FilamentMath.weight(fromLength: 1000, diameter: 1.75, density: 1.24)
        #expect(abs((afterLength.usedWeight - afterWeight.usedWeight) - expected) < 0.0001)
    }
}
