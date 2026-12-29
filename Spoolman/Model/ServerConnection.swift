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

    /// The last failure from a read or an action, shown as a banner until dismissed.
    var banner: SpoolmanError?
    /// A short success line (`Used 12.5 g from #4.`), cleared after a few seconds.
    private(set) var notice: String?
    private(set) var isRefreshing = false
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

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
        if let value = try? await currency { self.currency = value }
        if let value = try? await filaments { self.filaments = value.items }
        if let value = try? await vendors { self.vendors = value.items }
        if let value = try? await materials { self.materials = value.sorted() }
        if let value = try? await locations { self.locations = value.sorted() }
        if let value = try? await lots { self.lotNumbers = value.sorted() }
        if let value = try? await fields { self.spoolFields = value.sorted { $0.order < $1.order } }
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
        if changed { spools = updated }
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
        if changed { spools = updated }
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
