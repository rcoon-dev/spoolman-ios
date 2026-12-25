// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The servers the user added, the selected one, and their proxy secrets.
///
/// Metadata goes to a JSON file in Application Support (file protection on device); secrets go to
/// the `SecretStore` only. Plain class so it builds and tests on Linux; the app wraps it in an
/// `@Observable` model that mirrors `servers` and `selectedID` after each change.
@MainActor
public final class ServerRegistry {
    public private(set) var servers: [SavedServer] = []
    public private(set) var selectedID: UUID?
    public private(set) var loadError: String?

    public let fileURL: URL
    let secrets: any SecretStore

    struct FileContents: Codable {
        var version = 1
        var servers: [SavedServer]
        var selectedID: UUID?
    }

    public init(fileURL: URL, secrets: any SecretStore) {
        self.fileURL = fileURL
        self.secrets = secrets
        load()
    }

    public var selected: SavedServer? {
        servers.first { $0.id == selectedID } ?? servers.first
    }

    public func server(_ id: UUID) -> SavedServer? {
        servers.first { $0.id == id }
    }

    /// An existing server at the same address, so adding it again updates it.
    public func server(at address: ServerAddress) -> SavedServer? {
        servers.first { $0.address == address }
    }

    public func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            servers = []
            selectedID = nil
            return
        }
        do {
            let contents = try Self.decoder.decode(FileContents.self, from: data)
            servers = contents.servers
            selectedID = contents.selectedID
            loadError = nil
        } catch {
            loadError = "Saved servers could not be read: \(error.localizedDescription)"
        }
    }

    /// Adds (or replaces) a server and stores its secret. A nil or empty secret, or auth `.none`,
    /// removes any stored one. The server becomes the selected one.
    public func add(_ server: SavedServer, secret: String?) throws {
        try setSecret(server.auth.needsSecret ? secret : nil, account: server.secretAccount)
        servers.removeAll { $0.id == server.id }
        servers.append(server)
        selectedID = server.id
        try save()
    }

    /// Updates the metadata. Switching auth to `.none` also deletes the stored secret.
    public func update(_ server: SavedServer) throws {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
        servers[index] = server
        if !server.auth.needsSecret { try secrets.delete(server.secretAccount) }
        try save()
    }

    /// Replaces the secret. Nil or empty removes it.
    public func updateSecret(_ id: UUID, secret: String?) throws {
        guard let server = server(id) else { return }
        try setSecret(secret, account: server.secretAccount)
    }

    public func rename(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var server = server(id) else { return }
        server.name = trimmed
        try update(server)
    }

    public func select(_ id: UUID) throws {
        guard server(id) != nil else { return }
        selectedID = id
        try save()
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) throws {
        var copy = servers
        let moving = source.sorted().map { copy[$0] }
        for index in source.sorted(by: >) { copy.remove(at: index) }
        let before = source.filter { $0 < destination }.count
        copy.insert(contentsOf: moving, at: destination - before)
        servers = copy
        try save()
    }

    /// Removes the server and its secret from this device. Spoolman's data is untouched.
    public func forget(_ id: UUID) throws {
        guard let server = server(id) else { return }
        try secrets.delete(server.secretAccount)
        servers.removeAll { $0.id == id }
        if selectedID == id { selectedID = servers.first?.id }
        try save()
    }

    public func hasSecret(_ server: SavedServer) -> Bool {
        secret(for: server) != nil
    }

    func secret(for server: SavedServer) -> String? {
        (try? secrets.string(server.secretAccount)).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A client for the server. The secret is read from the store on every request, so a
    /// replaced secret takes effect at once and never sits in a long-lived property.
    public func client(for server: SavedServer,
                       session: URLSession = SpoolmanClient.makeSession()) -> SpoolmanClient {
        let secrets = self.secrets
        let account = server.secretAccount
        let auth = server.auth
        return SpoolmanClient(
            address: server.address,
            credentials: {
                guard auth.needsSecret else { return nil }
                return ProxyCredentials.make(auth, secret: try? secrets.string(account))
            },
            session: session
        )
    }

    /// Records a successful connect.
    public func noteConnected(_ id: UUID, version: String?, at date: Date = Date()) {
        guard var server = server(id) else { return }
        if let version, !version.isEmpty { server.serverVersion = version }
        server.lastConnectedAt = date
        try? update(server)
    }

    private func setSecret(_ secret: String?, account: String) throws {
        // Keep inner spaces and edge spaces (a password may have them); drop pasted newlines.
        let cleaned = secret?.trimmingCharacters(in: .newlines) ?? ""
        if cleaned.isEmpty {
            try secrets.delete(account)
        } else {
            try secrets.setString(cleaned, for: account)
        }
    }

    private func save() throws {
        let data = try Self.encoder.encode(FileContents(servers: servers, selectedID: selectedID))
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// `Spoolman/servers.json` in Application Support.
    public nonisolated static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Spoolman/servers.json")
    }
}
