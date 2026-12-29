// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Observation
import SpoolmanKit

// SpoolmanKit keeps the catalog state without depending on Observation; these wrappers redraw
// SwiftUI when that state changes.

@dynamicMemberLookup
@Observable
@MainActor
final class CatalogListObserver {
    @ObservationIgnored var base = CatalogListModel()
    private var revision = 0

    init() {
        base.onChange = { [weak self] in self?.revision += 1 }
    }

    subscript<T>(dynamicMember path: WritableKeyPath<CatalogListModel, T>) -> T {
        get {
            _ = revision
            return base[keyPath: path]
        }
        set {
            base[keyPath: path] = newValue
        }
    }

    subscript<T>(dynamicMember path: KeyPath<CatalogListModel, T>) -> T {
        _ = revision
        return base[keyPath: path]
    }

    func load(client: SpoolmanClient) async -> CatalogListModel.Snapshot? {
        await base.load(client: client)
    }

    func changed() {
        base.changed()
    }
}

@dynamicMemberLookup
@Observable
@MainActor
final class CatalogDetailObserver {
    @ObservationIgnored var base: CatalogDetailModel
    private var revision = 0

    init(_ base: CatalogDetailModel) {
        self.base = base
        base.onChange = { [weak self] in self?.revision += 1 }
    }

    subscript<T>(dynamicMember path: WritableKeyPath<CatalogDetailModel, T>) -> T {
        get {
            _ = revision
            return base[keyPath: path]
        }
        set {
            base[keyPath: path] = newValue
        }
    }

    subscript<T>(dynamicMember path: KeyPath<CatalogDetailModel, T>) -> T {
        _ = revision
        return base[keyPath: path]
    }

    func load(client: SpoolmanClient) async {
        await base.load(client: client)
    }

    func prepareDelete(client: SpoolmanClient) async {
        await base.prepareDelete(client: client)
    }

    func confirmDelete(client: SpoolmanClient, confirmed: CatalogUsage) async -> Bool {
        await base.confirmDelete(client: client, confirmed: confirmed)
    }

    func dismissError() {
        base.dismissError()
    }

    static func make(_ item: CatalogItem, connection: ServerConnection) -> CatalogDetailObserver {
        switch item {
        case .filament(let id):
            let filament = connection.filaments.first { $0.id == id }
            return CatalogDetailObserver(CatalogDetailModel(item: item, filament: filament))
        case .vendor(let id):
            let vendor = connection.vendors.first { $0.id == id }
            return CatalogDetailObserver(CatalogDetailModel(item: item, vendor: vendor))
        }
    }
}
