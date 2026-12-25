// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Spoolman colour strings: `RRGGBB` or `RRGGBBAA`, optionally with `#`, any case.
public enum HexColor {
    /// Upper-case without `#`, or nil when it is not 6 or 8 hex digits.
    public static func normalize(_ text: String) -> String? {
        var value = text.trimmingCharacters(in: .whitespaces).uppercased()
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 || value.count == 8,
              value.allSatisfy({ $0.isHexDigit }) else { return nil }
        return value
    }

    /// Red, green, blue, alpha in 0...1.
    public static func components(_ text: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        guard let value = normalize(text) else { return nil }
        let chars = Array(value)
        func byte(_ index: Int) -> Double {
            Double(Int(String(chars[index...(index + 1)]), radix: 16) ?? 0) / 255
        }
        return (byte(0), byte(2), byte(4), chars.count == 8 ? byte(6) : 1)
    }

    /// Relative luminance (sRGB, WCAG), for picking a readable label colour on a swatch.
    public static func luminance(_ text: String) -> Double? {
        guard let c = components(text) else { return nil }
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
    }
}
