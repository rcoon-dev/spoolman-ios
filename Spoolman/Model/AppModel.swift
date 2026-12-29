// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Observation
import SpoolmanKit

/// App-wide state: saved servers, the selected one, and its live `ServerConnection`.
///
/// Only the selected server is live. Switching servers drops the old connection and its data.
@Observable
@MainActor
final class AppModel {
    private(set) var servers: [SavedServer] = []
    private(set) var selectedServerID: UUID?
    private(set) var connection: ServerConnection?
    private(set) var loadError: String?

    @ObservationIgnored let registry: ServerRegistry
    @ObservationIgnored var currencyStorage: ServerCurrencyStore?
    @ObservationIgnored private(set) var isActive = true

    init(registry: ServerRegistry? = nil) {
        self.registry = registry
            ?? ServerRegistry(fileURL: ServerRegistry.defaultFileURL(), secrets: Self.defaultSecrets())
        mirror()
        if let selected = self.registry.selected { open(selected.id) }
    }

    private static func defaultSecrets() -> any SecretStore {
        #if canImport(Security)
        KeychainSecretStore(service: "dev.rcoon.spoolman")
        #else
        InMemorySecretStore()  // Linux type checks only; the app always has Security.
        #endif
    }

    var selectedServer: SavedServer? {
        servers.first { $0.id == selectedServerID }
    }

    func hasSecret(_ server: SavedServer) -> Bool {
        registry.hasSecret(server)
    }

    /// A client for an edited address and auth that uses the stored secret, so "Check" works
    /// when the user leaves the password blank.
    func clientWithStoredSecret(for server: SavedServer, address: ServerAddress, auth: ProxyAuth) -> SpoolmanClient {
        var probe = server
        probe.address = address
        probe.auth = auth
        return registry.client(for: probe)
    }

    // MARK: Selection

    func select(_ id: UUID?) {
        guard let id, id != selectedServerID, registry.server(id) != nil else { return }
        try? registry.select(id)
        open(id)
    }

    private func open(_ id: UUID) {
        connection?.stopLiveUpdates()
        connection = nil
        selectedServerID = id
        guard let server = registry.server(id) else { return }
        let live = ServerConnection(server: server, client: registry.client(for: server))
        live.onConnected = { [weak self] version in
            self?.registry.noteConnected(id, version: version)
            self?.mirror()
        }
        attachCurrencies(to: live)
        live.onSpoolsChanged = { [weak live] in
            guard let live else { return }
            WidgetSnapshotSync.shared.schedule(live)
        }
        connection = live
        if isActive {
            live.startLiveUpdates()
            Task { await live.refreshAll() }
        }
    }

    // MARK: Servers

    /// Saves a new or edited server. `secret`: `.some(nil)` removes it, nil keeps it.
    func save(_ server: SavedServer, secret: String??) throws {
        let isNew = registry.server(server.id) == nil
        if isNew {
            try registry.add(server, secret: secret ?? nil)
        } else {
            try registry.update(server)
            if let secret { try registry.updateSecret(server.id, secret: secret) }
        }
        mirror()
        if isNew || server.id == selectedServerID || selectedServerID == nil {
            try? registry.select(server.id)
            open(server.id)
        }
    }

    func rename(_ id: UUID, to name: String) {
        try? registry.rename(id, to: name)
        mirror()
        if id == selectedServerID, let connection { WidgetSnapshotSync.shared.schedule(connection) }
    }

    func forget(_ id: UUID) {
        try? registry.forget(id)
        mirror()
        if selectedServerID == id {
            connection?.stopLiveUpdates()
            connection = nil
            selectedServerID = nil
            if let next = registry.selected { open(next.id) }
        }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        try? registry.move(fromOffsets: source, toOffset: destination)
        mirror()
    }

    // MARK: Lifecycle

    /// Refreshes and subscribes to live updates when the app comes back to the foreground;
    /// closes the websocket when it leaves.
    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        guard let connection else { return }
        if active {
            connection.startLiveUpdates()
            Task { await connection.refreshAll() }
        } else {
            connection.stopLiveUpdates()
        }
    }

    // MARK: Widget links

    /// A spool a widget asked to open (`spoolman://spool/<id>?server=<id>`), until a screen shows it.
    var pendingSpoolLink: SpoolDeepLink.Target?
    /// Set with a list link (`spoolman://spools`), until the spool list shows.
    var pendingSpoolList = false

    func handle(_ url: URL) {
        if let target = SpoolDeepLink.parse(url) {
            if let server = target.serverID, let id = UUID(uuidString: server), id != selectedServerID,
               registry.server(id) != nil {
                select(id)
            }
            pendingSpoolList = false
            pendingSpoolLink = target
        } else if SpoolDeepLink.isListURL(url) {
            pendingSpoolLink = nil
            pendingSpoolList = true
        }
    }

    private func mirror() {
        servers = registry.servers
        loadError = registry.loadError
        if registry.loadError == nil && registry.servers.isEmpty { WidgetSnapshotSync.shared.clear() }
        if registry.loadError == nil { currencyStore().prune(keeping: registry.servers) }
    }
}
