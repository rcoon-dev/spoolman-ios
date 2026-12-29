// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import SpoolmanKit

extension AppModel {
    func currencyStore() -> ServerCurrencyStore {
        if let currencyStorage { return currencyStorage }
        let directory = registry.fileURL.deletingLastPathComponent()
        let store = ServerCurrencyStore(fileURL: directory.appendingPathComponent("currencies.json"))
        currencyStorage = store
        return store
    }

    /// Gives a new connection the currency last read from its own server.
    func attachCurrencies(to live: ServerConnection) {
        let store = currencyStore()
        let server = live.server
        if registry.loadError == nil { store.prune(keeping: registry.servers) }
        live.trackCurrency(store.currency(for: server)) { [weak self] code in
            guard let self else { return }
            // Ignore a late answer for a server that was forgotten or moved to another address.
            guard let current = self.registry.server(server.id), current.address == server.address else {
                return
            }
            store.set(code, for: current)
        }
    }
}
