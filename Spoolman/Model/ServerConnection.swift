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
    let catalogList = CatalogListObserver()
    let client: SpoolmanClient

    private(set) var info: ServerInfo?
    private(set) var currency = "" {
        didSet { currencyChanged?(currency) }
    }
    @ObservationIgnored var currencyChanged: ((String) -> Void)?
    /// Every spool, archived ones included, on a small server; the loaded pages on a large one.
    private(set) var spools: [Spool] {
        get { paging.items }
        set { spoolPager.synchronize(newValue) }
    }
    private(set) var spoolsLoaded = false
    let spoolPager: SpoolPager
    private var spoolPagingRevision = 0
    /// The pager, tracked for observation by SwiftUI views.
    var paging: SpoolPager {
        _ = spoolPagingRevision
        return spoolPager
    }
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
    /// Whether the websocket is open (for diagnostics; the UI does not depend on it).
    private(set) var isLive = false
    /// Set after the first successful websocket connection of this subscription.
    @ObservationIgnored private var liveConnectedBefore = false

    /// Called with Spoolman's version after a good refresh.
    @ObservationIgnored var onConnected: ((String?) -> Void)?
    /// Called whenever the spools may have changed, so the widgets' snapshot can follow.
    @ObservationIgnored var onSpoolsChanged: (() -> Void)?

    init(server: SavedServer, client: SpoolmanClient) {
        self.server = server
        self.client = client
        self.spoolPager = SpoolPager(client: client)
        spoolPager.onChange = { [weak self] in
            self?.spoolPagingRevision &+= 1
        }
    }

    var features: ServerFeatures { ServerFeatures(version: info?.version ?? server.serverVersion ?? "") }

    func spool(_ id: Int) -> Spool? {
        spools.first { $0.id == id } ?? paging.spool(id)
    }

    var money: CurrencyFormatter { CurrencyFormatter(currency: currency) }

    func price(_ value: Double) -> String {
        money.string(value)
    }

    /// Restores the currency last read from this server and remembers later changes.
    func trackCurrency(_ initial: String?, changed: @escaping (String) -> Void) {
        currency = initial ?? ""
        currencyChanged = changed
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
        try await spoolPager.reload()
        spoolsLoaded = spoolPager.isLoaded
        onSpoolsChanged?()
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
                upsert(spool)
            case .removeSpool(let id):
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
        spoolPager.upsert(spool)
        if let location = spool.location, !location.isEmpty, !locations.contains(location) {
            locations = (locations + [location]).sorted()
        }
        if let lot = spool.lotNumber, !lot.isEmpty, !lotNumbers.contains(lot) {
            lotNumbers = (lotNumbers + [lot]).sorted()
        }
        if !filaments.contains(where: { $0.id == spool.filament.id }) {
            filaments.append(spool.filament)
        }
        onSpoolsChanged?()
    }

    /// Puts the server's copy of a filament in the catalog and in every spool that uses it.
    func replace(_ filament: Filament) {
        add(filament)
        for index in spools.indices where spools[index].filament.id == filament.id {
            spools[index].filament = filament
        }
        onSpoolsChanged?()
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
        onSpoolsChanged?()
    }

    func removeSpool(_ id: Int) {
        spoolPager.remove(id)
        onSpoolsChanged?()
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

// Same file so the catalog screens can update the caches without widening their setters.
extension ServerConnection {
    func catalogRefresh() async {
        guard let snapshot = await catalogList.load(client: client) else { return }
        filaments = snapshot.filaments
        vendors = snapshot.vendors
        let current = CatalogFilamentFilter.materials(snapshot.filaments)
        materials = current.sorted()
    }

    func catalogSaved(_ filament: Filament, affectsSpools: Bool = false) {
        catalogList.changed()
        add(filament)
        guard affectsSpools else { return }
        var updated = spools
        var changed = false
        for index in updated.indices where updated[index].filament.id == filament.id {
            updated[index].filament = filament
            changed = true
        }
        if changed {
            spools = updated
            onSpoolsChanged?()
        }
    }

    func catalogSaved(_ vendor: Vendor, affectsFilaments: Bool = false) {
        catalogList.changed()
        add(vendor)
        guard affectsFilaments else { return }
        for index in filaments.indices where filaments[index].vendor?.id == vendor.id {
            filaments[index].vendor = vendor
        }
        var updated = spools
        var changed = false
        for index in updated.indices where updated[index].filament.vendor?.id == vendor.id {
            updated[index].filament.vendor = vendor
            changed = true
        }
        if changed {
            spools = updated
            onSpoolsChanged?()
        }
    }

    func catalogDeleted(_ item: CatalogItem) {
        catalogList.changed()
        switch item {
        case .filament(let id):
            filaments.removeAll { $0.id == id }
            materials = CatalogFilamentFilter.materials(filaments).sorted()
        case .vendor(let id):
            vendors.removeAll { $0.id == id }
            for index in filaments.indices where filaments[index].vendor?.id == id {
                filaments[index].vendor = nil
            }
            var updated = spools
            for index in updated.indices where updated[index].filament.vendor?.id == id {
                updated[index].filament.vendor = nil
            }
            spools = updated
        }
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
