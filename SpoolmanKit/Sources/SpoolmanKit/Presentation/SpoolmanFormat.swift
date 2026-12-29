// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Units and numbers the way Spoolman's web client shows them (client_v2 `utils/format.ts`).
///
/// Spoolman stores grams and millimetres. Weights show in g, switching to kg at 1000 g with the kg
/// value floored to one decimal (a "1.2 kg" spool really has at least 1.2 kg on it). Lengths are
/// entered in mm and shown in metres.
public enum SpoolmanFormat {
    /// `864` or `864.5`: whole grams stay whole, anything else gets one decimal.
    public static func grams(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int64(rounded)) }
        return String(format: "%.1f", rounded)
    }

    /// Rounds to a hundredth of a gram, below what any scale reads, to hide float noise such as
    /// `140.00000000000003`.
    public static func roundGrams(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    /// `"864 g"` or `"1.2 kg"` (Spoolman's `weightAuto`).
    public static func weight(_ grams: Double) -> String {
        let w = (grams * 10).rounded() / 10
        if w < 1000 { return self.grams(w) + " g" }
        return self.grams((w / 100).rounded(.down) / 10) + " kg"
    }

    /// Always in grams: `"1000 g"`, `"12.5 g"`. For inputs and exact values.
    public static func gramsWithUnit(_ grams: Double) -> String {
        self.grams(grams) + " g"
    }

    /// `"288 m"`, or `"4.5 m"` under 10 m, from millimetres.
    public static func length(_ millimetres: Double) -> String {
        let metres = millimetres / 1000
        if abs(metres) < 10 { return String(format: "%.1f m", metres) }
        return String(format: "%.0f m", metres)
    }

    /// `"1000 mm"`.
    public static func millimetres(_ value: Double) -> String {
        grams(value) + " mm"
    }

    /// Remaining as a whole percent of the initial weight; 0 when unknown.
    public static func percent(remaining: Double, initial: Double) -> Int {
        guard initial > 0 else { return 0 }
        return Int((remaining / initial * 100).rounded())
    }

    public static func density(_ value: Double) -> String {
        trimmed(value, maxDecimals: 3) + " g/cm³"
    }

    public static func diameter(_ value: Double) -> String {
        trimmed(value, maxDecimals: 2) + " mm"
    }

    public static func temperature(_ value: Int) -> String {
        "\(value) °C"
    }

    /// `"€19.99"` with the server's currency code (Spoolman setting `currency`).
    /// A missing or invalid code gives a plain localized number.
    public static func price(_ value: Double, currency: String? = "EUR", locale: Locale = .autoupdatingCurrent) -> String {
        CurrencyFormatter(currency: currency, locale: locale).string(value)
    }

    /// Reads a number typed by the user, accepting `.` or `,` as the decimal mark and ignoring
    /// spaces and a trailing unit (`"12,5 g"`). Nil for empty or invalid text.
    public static func parseNumber(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for unit in ["kg", "mm", "g", "m"] where cleaned.hasSuffix(unit) {
            cleaned = String(cleaned.dropLast(unit.count))
            break
        }
        cleaned = cleaned.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
        if cleaned.contains(","), !cleaned.contains(".") {
            cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
        } else {
            cleaned = cleaned.replacingOccurrences(of: ",", with: "")
        }
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    static func trimmed(_ value: Double, maxDecimals: Int) -> String {
        var text = String(format: "%.\(maxDecimals)f", value)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

/// Spoolman's filament maths (`spoolman/math.py`).
public enum FilamentMath {
    /// Grams of filament in `length` mm: density × π (d/2)² × length / 1000.
    public static func weight(fromLength length: Double, diameter: Double, density: Double) -> Double {
        let volumeCubicMillimetres = length * Double.pi * pow(diameter / 2, 2)
        return density * volumeCubicMillimetres / 1000
    }

    /// Millimetres of filament in `weight` g.
    public static func length(fromWeight weight: Double, diameter: Double, density: Double) -> Double {
        guard density > 0, diameter > 0 else { return 0 }
        let volumeCubicMillimetres = weight / density * 1000
        return volumeCubicMillimetres / (Double.pi * pow(diameter / 2, 2))
    }
}
