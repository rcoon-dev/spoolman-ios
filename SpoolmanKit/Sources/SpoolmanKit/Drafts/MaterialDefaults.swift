// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Typical densities (g/cm³) and temperatures for common materials, to pre-fill a new filament.
/// Spoolman needs a density to turn weight into length; the label on the box wins when known.
public enum MaterialDefaults {
    public struct Values: Equatable, Sendable {
        public var density: Double
        public var extruderTemp: Int?
        public var bedTemp: Int?
    }

    /// Suggestions for the material picker, in order.
    public static let common = ["PLA", "PETG", "ABS", "ASA", "TPU", "PA", "PC", "PVA", "HIPS", "PP"]

    static let table: [String: Values] = [
        "PLA": Values(density: 1.24, extruderTemp: 210, bedTemp: 60),
        "PLA+": Values(density: 1.24, extruderTemp: 215, bedTemp: 60),
        "PETG": Values(density: 1.27, extruderTemp: 240, bedTemp: 80),
        "ABS": Values(density: 1.04, extruderTemp: 250, bedTemp: 100),
        "ASA": Values(density: 1.07, extruderTemp: 255, bedTemp: 100),
        "TPU": Values(density: 1.21, extruderTemp: 225, bedTemp: 50),
        "PA": Values(density: 1.14, extruderTemp: 265, bedTemp: 90),
        "NYLON": Values(density: 1.14, extruderTemp: 265, bedTemp: 90),
        "PC": Values(density: 1.20, extruderTemp: 270, bedTemp: 110),
        "PVA": Values(density: 1.23, extruderTemp: 200, bedTemp: 60),
        "HIPS": Values(density: 1.04, extruderTemp: 235, bedTemp: 100),
        "PP": Values(density: 0.90, extruderTemp: 230, bedTemp: 85),
    ]

    /// Values for a material name; "PLA-CF" and "Silk PLA" fall back to PLA. Nil when unknown.
    public static func values(for material: String) -> Values? {
        let key = material.trimmingCharacters(in: .whitespaces).uppercased()
        guard !key.isEmpty else { return nil }
        if let exact = table[key] { return exact }
        let words = key.split(whereSeparator: { !$0.isLetter && $0 != "+" }).map(String.init)
        for word in words { if let match = table[word] { return match } }
        return nil
    }

    /// Spoolman's own fallback density when nothing better is known.
    public static let fallbackDensity = 1.24
}
