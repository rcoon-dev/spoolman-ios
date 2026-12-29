// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Observation
import SpoolmanKit

/// One live server: its client, its info and currency, the spools, and the catalog every form
/// shares (filaments, vendors, materials, locations, lot numbers, extra fields). Also the error
/// banner and the success toast.
///
/// Screens read from here and send changes through `perform`, then put the returned spool back
/// with `upsert`, so the list and the detail always show the server's latest copy.
@Observable
@MainActor
final class ServerConnection {
    let server: SavedServer
    let client: SpoolmanClient

    private(set) var info: ServerInfo?
    private(set) var currency = "EUR"
    /// Every spool, archived ones included, newest first.
    private(set) var spools: [Spool] = []
    private(set) var spoolsLoaded = false
    private(set) var filaments: [Filament] = []
    private(set) var vendors: [Vendor] = []
    private(set) var materials: [String] = []
    private(set) var locations: [String] = []
    private(set) var lotNumbers: [String] = []
    private(set) var spoolFields: [ExtraField] = []
    private(set) var filamentFields: [ExtraField] = []
    private(set) var vendorFields: [ExtraField] = []

    /// The last failure from a read or an action, shown as a banner until dismissed.
    var banner: SpoolmanError?
    /// A short success line (`Used 12.5 g from #4.`), cleared after a few seconds.
    private(set) var notice: String?
    private(set) var isRefreshing = false
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    /// The websocket subscription while the app is in the foreground.
    @ObservationIgnored private var live: LiveUpdates?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    /// Counts spool changes applied from websocket events, so a list load that started before
    /// one of them does not overwrite it with an older copy.
    @ObservationIgnored private var liveSpoolChanges = 0
    /// Whether the websocket is open (for diagnostics; the UI does not depend on it).
    private(set) var isLive = false
    /// Set after the first successful websocket connection of this subscription.
    @ObservationIgnored private var liveConnectedBefore = false

    /// Called with Spoolman's version after a good refresh.
    @ObservationIgnored var onConnected: ((String?) -> Void)?

    init(server: SavedServer, client: SpoolmanClient) {
        self.server = server
        self.client = client
    }

    var features: ServerFeatures { ServerFeatures(version: info?.version ?? server.serverVersion ?? "") }

    func spool(_ id: Int) -> Spool? {
        spools.first { $0.id == id }
    }

    func price(_ value: Double) -> String {
        SpoolmanFormat.price(value, currency: currency)
    }

    // MARK: Loading

    /// Info, currency, spools, and the catalog. Called on open, on foreground, and on pull to
    /// refresh.
    func refreshAll() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let info = try await client.info()
            self.info = info
            try await reloadSpools()
            await reloadCatalog()
            if banner?.isConnectionProblem == true { banner = nil }
            onConnected?(info.version)
        } catch {
            report(error)
        }
    }

    func reloadSpools() async throws {
        for _ in 0..<3 {
            let before = liveSpoolChanges
            let page = try await client.spools(SpoolQuery(allowArchived: true, sort: "id:desc"))
            if liveSpoolChanges == before {
                spools = page.items
                spoolsLoaded = true
                return
            }
            // A live event changed a spool while this load was in flight; load again.
        }
        let page = try await client.spools(SpoolQuery(allowArchived: true, sort: "id:desc"))
        spools = page.items
        spoolsLoaded = true
    }

    /// The pickers' data. Failures here are quiet: the forms still work with typed values.
    func reloadCatalog() async {
        async let currency = client.currency()
        async let filaments = client.filaments(FilamentQuery(sort: "vendor.name:asc,name:asc"))
        async let vendors = client.vendors()
        async let materials = client.materials()
        async let locations = client.locations()
        async let lots = client.lotNumbers()
        async let fields = client.extraFields("spool")
        async let filamentFields = client.extraFields("filament")
        async let vendorFields = client.extraFields("vendor")
        if let value = try? await currency { self.currency = value }
        if let value = try? await filaments { self.filaments = value.items }
        if let value = try? await vendors { self.vendors = value.items }
        if let value = try? await materials { self.materials = value.sorted() }
        if let value = try? await locations { self.locations = value.sorted() }
        if let value = try? await lots { self.lotNumbers = value.sorted() }
        if let value = try? await fields { self.spoolFields = ExtraField.sorted(value) }
        if let value = try? await filamentFields { self.filamentFields = ExtraField.sorted(value) }
        if let value = try? await vendorFields { self.vendorFields = ExtraField.sorted(value) }
    }

    // MARK: Live updates

    /// Subscribes to Spoolman's websocket. Call while the app is in the foreground.
    func startLiveUpdates() {
        guard liveTask == nil else { return }
        let updates = LiveUpdates(client: client)
        live = updates
        liveTask = Task { [weak self] in
            await updates.run { [weak self] update in
                await self?.apply(update)
            }
        }
    }

    /// Closes the websocket, for example when the app goes to the background or the server
    /// is switched.
    func stopLiveUpdates() {
        liveTask?.cancel()
        liveTask = nil
        if let live { Task { await live.stop() } }
        live = nil
        isLive = false
        liveConnectedBefore = false
    }

    private func apply(_ update: LiveUpdate) async {
        switch update {
        case .connected:
            isLive = true
            // Events sent while disconnected are lost, so reload after a reconnect. The first
            // connection follows the refresh on open or foreground, so it needs no reload.
            if liveConnectedBefore { await refreshQuietly() }
            liveConnectedBefore = true
        case .disconnected:
            isLive = false
        case .event(let event):
            switch LiveChange(event: event) {
            case .upsertSpool(let spool):
                liveSpoolChanges += 1
                upsert(spool)
            case .removeSpool(let id):
                liveSpoolChanges += 1
                removeSpool(id)
            case .reloadSpools:
                await refreshQuietly()
            case .currency(let code):
                currency = code
            case .none:
                break
            }
        }
    }

    /// Reloads spools and the catalog without touching the banner: a failed background reload
    /// leaves the last data on screen, and pull to refresh reports errors as usual.
    private func refreshQuietly() async {
        try? await reloadSpools()
        await reloadCatalog()
    }

    // MARK: Local updates

    /// Puts the server's copy of a spool in the list (new ones go first).
    func upsert(_ spool: Spool) {
        if let index = spools.firstIndex(where: { $0.id == spool.id }) {
            spools[index] = spool
        } else {
            spools.insert(spool, at: 0)
        }
        if let location = spool.location, !location.isEmpty, !locations.contains(location) {
            locations = (locations + [location]).sorted()
        }
        if let lot = spool.lotNumber, !lot.isEmpty, !lotNumbers.contains(lot) {
            lotNumbers = (lotNumbers + [lot]).sorted()
        }
        if !filaments.contains(where: { $0.id == spool.filament.id }) {
            filaments.append(spool.filament)
        }
    }

    /// Puts the server's copy of a filament in the catalog and in every spool that uses it.
    func replace(_ filament: Filament) {
        add(filament)
        for index in spools.indices where spools[index].filament.id == filament.id {
            spools[index].filament = filament
        }
    }

    /// Puts the server's copy of a vendor in the catalog and wherever a filament names it.
    func replace(_ vendor: Vendor) {
        add(vendor)
        for index in filaments.indices where filaments[index].vendor?.id == vendor.id {
            filaments[index].vendor = vendor
        }
        for index in spools.indices where spools[index].filament.vendor?.id == vendor.id {
            spools[index].filament.vendor = vendor
        }
    }

    func removeSpool(_ id: Int) {
        spools.removeAll { $0.id == id }
    }

    func add(_ filament: Filament) {
        filaments.removeAll { $0.id == filament.id }
        filaments.append(filament)
        if let material = filament.material, !material.isEmpty, !materials.contains(material) {
            materials = (materials + [material]).sorted()
        }
        if let vendor = filament.vendor { add(vendor) }
    }

    func add(_ vendor: Vendor) {
        vendors.removeAll { $0.id == vendor.id }
        vendors.append(vendor)
        vendors.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Actions

    /// Runs an action, shows its error as the banner, and returns its value.
    @discardableResult
    func perform<T>(_ action: () async throws -> T) async -> T? {
        do {
            return try await action()
        } catch {
            report(error)
            return nil
        }
    }

    /// Archives or unarchives a spool (reversible; no confirmation). Returns whether it worked.
    @discardableResult
    func setArchived(_ spool: Spool, _ archived: Bool) async -> Bool {
        guard let updated = await perform({ try await client.setArchived(spool.id, archived) }) else { return false }
        upsert(updated)
        announce(archived ? "Archived #\(spool.id)." : "Restored #\(spool.id).")
        return true
    }

    /// Deletes a spool for good. Callers confirm first. Returns whether it worked.
    @discardableResult
    func delete(_ spool: Spool) async -> Bool {
        do {
            try await client.deleteSpool(spool.id)
        } catch {
            // Already gone elsewhere: the goal is reached.
            if case .notFound = SpoolmanError.from(transport: error) {} else {
                report(error)
                return false
            }
        }
        removeSpool(spool.id)
        announce("Deleted #\(spool.id).")
        return true
    }

    /// Shows a success line for four seconds.
    func announce(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func clearNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    func report(_ error: Error) {
        let mapped = SpoolmanError.from(transport: error)
        if mapped != .cancelled { banner = mapped }
    }
}

extension SpoolmanError {
    /// Offline, refused, or a proxy asking: cleared by the next good refresh.
    var isConnectionProblem: Bool {
        switch self {
        case .unreachable, .untrustedCertificate, .insecureHTTP, .needsCredentials, .notSpoolman: return true
        default: return false
        }
    }
}
