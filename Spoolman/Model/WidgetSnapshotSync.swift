// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import SpoolmanKit
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Keeps the widgets' snapshot in the shared App Group container up to date.
///
/// The snapshot follows the selected server. Writes are coalesced, and the widgets are told to
/// reload only when the file changed, at most once per throttle interval. When the App Group
/// container is unavailable (no App Group entitlement), nothing is written.
@MainActor
final class WidgetSnapshotSync {
    static let shared = WidgetSnapshotSync()

    private let store: WidgetSnapshotStore?
    private var pending: Task<Void, Never>?
    private var trailingReload: Task<Void, Never>?
    private var throttle = WidgetReloadThrottle(minimumInterval: 10)
    private var generation = 0

    init(store: WidgetSnapshotStore? = SharedContainer.snapshotURL().map { WidgetSnapshotStore(url: $0) }) {
        self.store = store
    }

    /// Whether the shared container is available to this build.
    var isAvailable: Bool { store != nil }

    /// Records the connection's spools soon. On a large (paged) server the loaded pages are only
    /// part of the list, so all spools are read from the server first.
    func schedule(_ connection: ServerConnection) {
        guard store != nil else { return }
        generation += 1
        let gen = generation
        pending?.cancel()
        pending = Task { [weak self, weak connection] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, let connection, gen == self.generation else { return }
            await self.capture(connection, gen: gen)
        }
    }

    /// Removes the snapshot, for example when no server is saved any more.
    func clear() {
        guard let store else { return }
        generation += 1
        pending?.cancel()
        guard store.read() != nil else { return }
        store.clear()
        reloadWidgets()
    }

    private func capture(_ connection: ServerConnection, gen: Int) async {
        guard connection.spoolsLoaded else { return }
        var spools = connection.spools
        if connection.paging.isPaged {
            var query = SpoolQuery(allowArchived: true, sort: "id:asc")
            query.limit = nil
            guard let page = try? await connection.client.spools(query) else { return }
            spools = page.items
        }
        guard gen == generation, !Task.isCancelled else { return }
        let server = connection.server
        let snapshot = WidgetSnapshot.make(serverID: server.id.uuidString, serverName: server.name,
                                           spools: spools, now: Date())
        write(snapshot)
    }

    private func write(_ snapshot: WidgetSnapshot) {
        guard let store else { return }
        do {
            if try store.write(snapshot) { reloadWidgets() }
        } catch {
            // The widgets keep the last snapshot; nothing to show in the app.
        }
    }

    private func reloadWidgets() {
        #if canImport(WidgetKit)
        let now = Date()
        if throttle.shouldReload(now: now) {
            trailingReload?.cancel()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        // Too soon: reload once the interval has passed, so the last change is not lost.
        guard trailingReload == nil else { return }
        let delay = throttle.delay(now: now)
        trailingReload = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.trailingReload = nil
            _ = self.throttle.shouldReload(now: Date())
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }
}
