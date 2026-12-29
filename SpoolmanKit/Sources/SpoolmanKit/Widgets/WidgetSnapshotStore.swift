// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Where the app and the widgets share the snapshot: the App Group container named by the
/// `SpoolmanAppGroup` Info.plist key (set from `SPOOLMAN_APP_GROUP` in Config/Spoolman.xcconfig).
///
/// App Groups need a paid Apple Developer Program membership. Without the entitlement (a free
/// Personal Team, or an unsigned build) the container is nil, and the app skips writing while
/// the widgets show a setup message.
public enum SharedContainer {
    public static let infoKey = "SpoolmanAppGroup"
    public static let fileName = "widget-snapshot.json"

    /// The configured group id, or nil when missing, empty, or an unexpanded build setting.
    public static func appGroupIdentifier(in bundle: Bundle = .main) -> String? {
        guard let id = bundle.object(forInfoDictionaryKey: infoKey) as? String else { return nil }
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
        return trimmed
    }

    /// The snapshot file in the App Group container, or nil when the container is unavailable.
    public static func snapshotURL(bundle: Bundle = .main, fileManager: FileManager = .default) -> URL? {
        #if canImport(Darwin)
        guard let group = appGroupIdentifier(in: bundle),
              let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return nil
        }
        return container.appendingPathComponent(fileName)
        #else
        return nil
        #endif
    }
}

/// Reads and writes `widget-snapshot.json`.
public struct WidgetSnapshotStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public init(directory: URL) {
        url = directory.appendingPathComponent(SharedContainer.fileName)
    }

    static func coder() -> (JSONEncoder, JSONDecoder) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (encoder, decoder)
    }

    public func encode(_ snapshot: WidgetSnapshot) throws -> Data {
        try Self.coder().0.encode(snapshot)
    }

    /// Writes atomically. Returns false when the stored snapshot already has the same content
    /// and was written less than `refreshInterval` ago, so callers can skip a widget reload.
    @discardableResult
    public func write(_ snapshot: WidgetSnapshot, refreshInterval: TimeInterval = 15 * 60) throws -> Bool {
        if let old = read(), old.hasSameContent(as: snapshot) {
            let age = snapshot.generatedAt.timeIntervalSince(old.generatedAt)
            if age >= 0 && age < refreshInterval { return false }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(snapshot).write(to: url, options: .atomic)
        return true
    }

    /// Nil when missing, unreadable, or written by a newer schema.
    public func read() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let snapshot = try? Self.coder().1.decode(WidgetSnapshot.self, from: data) else { return nil }
        guard snapshot.schemaVersion <= WidgetSnapshot.currentSchemaVersion else { return nil }
        return snapshot
    }

    public func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Limits how often the widgets are told to reload (WidgetKit budgets reloads).
public struct WidgetReloadThrottle: Sendable {
    public var minimumInterval: TimeInterval
    public private(set) var lastReload: Date?

    public init(minimumInterval: TimeInterval = 10) {
        self.minimumInterval = minimumInterval
    }

    /// True when a reload may happen now; records it.
    public mutating func shouldReload(now: Date) -> Bool {
        if let last = lastReload, now.timeIntervalSince(last) < minimumInterval, now >= last {
            return false
        }
        lastReload = now
        return true
    }

    /// Seconds until a reload is allowed again, or 0 when it is allowed now.
    public func delay(now: Date) -> TimeInterval {
        guard let last = lastReload else { return 0 }
        let elapsed = now.timeIntervalSince(last)
        if elapsed < 0 { return 0 }
        return max(0, minimumInterval - elapsed)
    }
}
