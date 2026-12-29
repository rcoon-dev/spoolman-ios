// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// The last currency read from each saved server, so switching to a server shows its own
/// currency before the network answers. Kept apart from `servers.json`; it holds no secrets.
@MainActor
public final class ServerCurrencyStore {
    private struct Entry: Codable, Equatable {
        var address: ServerAddress
        /// Empty when the server answered with a missing or invalid currency.
        var code: String
    }

    private var entries: [String: Entry] = [:]
    public let fileURL: URL?

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
        }
    }

    /// The saved code for this server at its current address, or nil.
    public func currency(for server: SavedServer) -> String? {
        guard let entry = entries[server.id.uuidString], entry.address == server.address else {
            return nil
        }
        return CurrencyFormatter.normalize(entry.code)
    }

    public func formatter(for server: SavedServer,
                          locale: Locale = .autoupdatingCurrent) -> CurrencyFormatter {
        CurrencyFormatter(currency: currency(for: server), locale: locale)
    }

    public func set(_ currency: String?, for server: SavedServer) {
        let entry = Entry(address: server.address, code: CurrencyFormatter.normalize(currency) ?? "")
        guard entries[server.id.uuidString] != entry else { return }
        entries[server.id.uuidString] = entry
        save()
    }

    /// Drops currencies of forgotten servers and of servers whose address changed.
    public func prune(keeping servers: [SavedServer]) {
        var kept: [String: Entry] = [:]
        for server in servers {
            let key = server.id.uuidString
            if let entry = entries[key], entry.address == server.address {
                kept[key] = entry
            }
        }
        guard kept != entries else { return }
        entries = kept
        save()
    }

    private func save() {
        guard let fileURL else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(entries)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: fileURL, options: .atomic)
            #endif
        } catch {
            // Only a cache: the server is read again on the next refresh.
        }
    }
}
