// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// What a Spoolman version can do, from `/info`'s `version`.
public struct ServerFeatures: Equatable, Sendable {
    /// Oldest version this app is meant for (the release its fixtures and contract tests use is
    /// `SpoolmanKit.testedServerVersion`).
    public static let minimumVersion = "0.12.0"
    /// `PUT /spool/{id}/measure` arrived in 0.17.0. Older servers get a computed PATCH instead.
    public static let measureVersion = "0.17.0"

    public let version: [Int]

    public init(version text: String) {
        version = Self.parse(text)
    }

    public var hasMeasure: Bool { Self.compare(version, Self.parse(Self.measureVersion)) >= 0 }
    public var isSupported: Bool { version.isEmpty || Self.compare(version, Self.parse(Self.minimumVersion)) >= 0 }

    /// `"0.27.1"` → [0, 27, 1]; `"v0.28.0-rc1"` → [0, 28, 0]; unknown → [].
    static func parse(_ text: String) -> [Int] {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") { trimmed.removeFirst() }
        let core = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" || $0 == " " }).first ?? ""
        let parts = core.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return [] }
        return parts.compactMap { $0 }
    }

    static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}
