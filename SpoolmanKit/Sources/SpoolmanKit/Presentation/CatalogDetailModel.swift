// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Loading, checking usage, and deleting one filament or vendor.
@MainActor
public final class CatalogDetailModel {
    /// Tells the app to redraw.
    public var onChange: (() -> Void)?
    public let item: CatalogItem
    public private(set) var filament: Filament? { didSet { onChange?() } }
    public private(set) var vendor: Vendor? { didSet { onChange?() } }
    public private(set) var usage: CatalogUsage? { didSet { onChange?() } }
    public private(set) var error: String? { didSet { onChange?() } }
    public private(set) var missing = false { didSet { onChange?() } }
    public private(set) var checking = false { didSet { onChange?() } }
    public private(set) var deleting = false { didSet { onChange?() } }
    /// Non-nil while the confirmation dialog should be shown.
    public var confirmation: CatalogUsage? { didSet { onChange?() } }

    private var revision = 0

    public init(item: CatalogItem, filament: Filament? = nil, vendor: Vendor? = nil) {
        self.item = item
        self.filament = filament
        self.vendor = vendor
    }

    public var name: String {
        switch item {
        case .filament(let id): return filament?.catalogName ?? "Filament #\(id)"
        case .vendor(let id): return vendor?.name ?? "Vendor #\(id)"
        }
    }

    public var confirmationTitle: String {
        "Delete \(item.noun) \"\(name)\"?"
    }

    public func load(client: SpoolmanClient) async {
        if deleting || missing { return }
        revision += 1
        let current = revision
        do {
            switch item {
            case .filament(let id):
                let fresh = try await client.filament(id)
                guard current == revision else { return }
                filament = fresh
            case .vendor(let id):
                let fresh = try await client.vendor(id)
                guard current == revision else { return }
                vendor = fresh
            }
            let freshUsage = try await client.catalogUsage(item)
            guard current == revision else { return }
            usage = freshUsage
            error = nil
        } catch {
            guard current == revision else { return }
            handle(error)
        }
    }

    public func saved(_ filament: Filament) {
        revision += 1
        self.filament = filament
        error = nil
    }

    public func saved(_ vendor: Vendor) {
        revision += 1
        self.vendor = vendor
        error = nil
    }

    /// Checks usage again, then asks for confirmation or explains why deletion is blocked.
    public func prepareDelete(client: SpoolmanClient) async {
        guard !checking && !deleting && !missing else { return }
        checking = true
        defer { checking = false }
        revision += 1
        do {
            let fresh = try await client.catalogUsage(item)
            usage = fresh
            if fresh.blocksDeletion {
                error = fresh.blockedMessage
                confirmation = nil
            } else {
                error = nil
                confirmation = fresh
            }
        } catch {
            usage = nil
            handle(error)
        }
    }

    /// Deletes after the user confirms. Returns true when the item is gone.
    public func confirmDelete(client: SpoolmanClient, confirmed: CatalogUsage) async -> Bool {
        guard !deleting && !missing else { return false }
        deleting = true
        defer { deleting = false }
        confirmation = nil
        revision += 1
        do {
            try await client.deleteCatalogItem(item, confirmedUsage: confirmed)
            missing = true
            error = nil
            return true
        } catch {
            let mapped = CatalogDeleteError.map(error, item: item, usage: nil)
            if let fresh = mapped.usage { usage = fresh }
            if mapped != .other(.cancelled) { self.error = mapped.message }
            return false
        }
    }

    public func dismissError() {
        error = nil
    }

    private func handle(_ error: Error) {
        if case .notFound = SpoolmanError.from(transport: error) {
            missing = true
            self.error = nil
            return
        }
        let mapped = SpoolmanError.from(transport: error)
        if mapped == .cancelled { return }
        // Don't leave an old usage result looking current.
        usage = nil
        self.error = CatalogMessage.error(error)
    }
}

/// Search, filters, and loading state for the Filaments and Vendors lists.
@MainActor
public final class CatalogListModel {
    /// Tells the app to redraw.
    public var onChange: (() -> Void)?
    public var filamentFilter = CatalogFilamentFilter() { didSet { onChange?() } }
    public var vendorFilter = CatalogVendorFilter() { didSet { onChange?() } }
    public private(set) var loaded = false { didSet { onChange?() } }
    public private(set) var loading = false { didSet { onChange?() } }
    public private(set) var error: String? { didSet { onChange?() } }

    private var mutation = 0
    private var requests = 0

    public init() {}

    public struct Snapshot: Sendable {
        public var filaments: [Filament]
        public var vendors: [Vendor]
        public var currency: String?
    }

    /// Loads both lists. Returns nil on failure or when a newer load or a local change
    /// superseded this one.
    public func load(client: SpoolmanClient) async -> Snapshot? {
        requests += 1
        let current = requests
        let started = mutation
        loading = true
        defer {
            if current == requests { loading = false }
        }
        do {
            async let filaments = client.filaments()
            async let vendors = client.vendors()
            async let currency = try? client.currency()
            let result = Snapshot(filaments: try await filaments.items,
                                  vendors: try await vendors.items,
                                  currency: await currency)
            guard current == requests, started == mutation else { return nil }
            filamentFilter.reconcile(filaments: result.filaments, vendors: result.vendors)
            loaded = true
            error = nil
            return result
        } catch {
            guard current == requests, started == mutation else { return nil }
            if SpoolmanError.from(transport: error) != .cancelled {
                self.error = CatalogMessage.error(error)
            }
            return nil
        }
    }

    /// A local change makes any list load already in flight stale.
    public func changed() {
        mutation += 1
    }
}
