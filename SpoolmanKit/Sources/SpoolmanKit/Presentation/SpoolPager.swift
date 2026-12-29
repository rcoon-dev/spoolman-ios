// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// The spool list, loaded a page at a time.
///
/// Every full refresh first asks for one page of all spools. When that is the whole server, the
/// list stays complete and the device filters and sorts it. Larger servers load further pages
/// on demand, with filters and sorting sent to Spoolman.
@MainActor
public final class SpoolPager {
    private struct State {
        var items: [Spool] = []
        var isPaged = false
        var filter = SpoolFilter()
        var request = SpoolPagingRequest.probe(pageSize: 100)
        var offset = 0
        var anchor: Spool?
        var total: Int?
        var hasMore = false
        var seen: Set<Int> = []
        var dirty = false
    }

    private enum Change {
        case upsert(Spool)
        case remove(Int)
    }

    public nonisolated static let defaultPageSize = 100

    /// Called after any displayed state changes, so the app can tell SwiftUI to redraw.
    public var onChange: (() -> Void)?
    public let pageSize: Int
    public private(set) var filter = SpoolFilter() { didSet { onChange?() } }
    public private(set) var isLoaded = false { didSet { onChange?() } }
    public private(set) var isReloading = false { didSet { onChange?() } }
    public private(set) var isLoadingMore = false { didSet { onChange?() } }
    public private(set) var loadError: SpoolmanError? { didSet { onChange?() } }
    /// All spools on the server, archived ones included, as of the last full refresh and later
    /// changes made through this app.
    public private(set) var serverCount = 0 { didSet { onChange?() } }
    /// Changes whenever loading settles, so a footer that is still on screen asks again.
    public private(set) var revision = 0 { didSet { onChange?() } }
    private(set) var needsReset = false { didSet { onChange?() } }

    private var state = State() { didSet { onChange?() } }
    private var retained: [Int: Spool] = [:] { didSet { onChange?() } }

    private let client: SpoolmanClient
    private var generation = 0
    private var mutations = 0
    private var started = false
    private var fullReload = false
    private var maxID = 0
    private var journal: [Change] = []
    private var retryFull = false
    private var opened: [Int] = []
    private let searchDelay: Duration


    public init(client: SpoolmanClient, pageSize: Int = SpoolPager.defaultPageSize,
                searchDelay: Duration = .milliseconds(300)) {
        self.client = client
        self.pageSize = max(1, pageSize)
        self.searchDelay = searchDelay
    }

    public var items: [Spool] { state.items }
    public var isPaged: Bool { state.isPaged }
    public var hasMore: Bool { state.hasMore }
    public var totalCount: Int? { state.total }
    public var loadedFilter: SpoolFilter { state.filter }

    /// Rows to show. A filter the view has just changed shows nothing until its page arrives.
    public func visible(_ current: SpoolFilter? = nil) -> [Spool] {
        let current = current ?? filter
        guard state.isPaged else { return current.apply(state.items) }
        let normalized = Self.normalized(current)
        guard normalized == state.filter, !needsReset || isReloading else { return [] }
        return Self.visible(state)
    }

    public func isPending(_ current: SpoolFilter) -> Bool {
        state.isPaged && Self.normalized(current) != state.filter
    }

    /// A spool for a detail screen, including one a refresh or filter change took off the list.
    public func spool(_ id: Int) -> Spool? {
        state.items.first { $0.id == id } ?? (state.isPaged ? retained[id] : nil)
    }

    /// Number of matching spools, when the server's filters cover the whole query.
    public var matchingCount: Int? {
        guard state.isPaged else { return visible().count }
        if !hasMore { return Self.visible(state).count }
        guard state.request.isExact, state.filter.search.isEmpty else { return nil }
        return state.total
    }

    public func footer(for visible: [Spool]) -> String {
        let totals = SpoolTotals(visible)
        guard state.isPaged, hasMore else { return totals.summary }
        let weight = SpoolmanFormat.weight(totals.remainingWeight)
        if let count = matchingCount {
            return "Showing \(visible.count) of \(count) spools, \(weight) left in loaded spools"
        }
        let noun = visible.count == 1 ? "spool" : "spools"
        return "Showing \(visible.count) \(noun), \(weight) left in loaded spools"
    }

    // MARK: Loading

    /// Loads the first page again and drops every later page.
    public func reload() async throws {
        try await restart(full: true, debounce: false)
    }

    /// Changes search, filters, or sort. On a small server this makes no request.
    public func setFilter(_ newFilter: SpoolFilter, debounceSearch: Bool = false) async {
        await changeFilter(newFilter, debounceSearch: debounceSearch)?.value
    }

    /// Applies a filter change immediately, before the call returns, and loads in the background.
    @discardableResult
    public func changeFilter(_ newFilter: SpoolFilter, debounceSearch: Bool = false) -> Task<Void, Never>? {
        let next = Self.normalized(newFilter)
        guard next != filter else { return nil }
        let searchChanged = next.search != filter.search
        filter = next
        guard started else { return nil }

        // A full refresh in flight reads the latest filter before it commits.
        if isReloading && fullReload {
            if state.isPaged { clearForFilterChange() }
            return nil
        }
        guard state.isPaged || needsReset else { return nil }
        clearForFilterChange()
        let task = beginRestart(full: false, debounce: debounceSearch && searchChanged)
        return Task { @MainActor in
            _ = try? await task.value
        }
    }

    /// Loads the next page unless another load is running or everything is loaded.
    public func loadMore() async {
        guard isLoaded, state.isPaged, state.hasMore, !isReloading, !isLoadingMore, !needsReset else { return }
        let gen = generation
        isLoadingMore = true
        loadError = nil
        let task = Task { @MainActor in
            await self.performLoadMore(gen: gen)
        }
        await task.value
    }

    private func performLoadMore(gen: Int) async {
        defer {
            if gen == generation {
                isLoadingMore = false
                revision += 1
            }
        }
        do {
            for _ in 0..<3 {
                guard gen == generation else { return }
                let before = mutations
                let base = state
                var next = base
                if base.dirty {
                    next = try await rebuild(base, gen: gen, additional: pageSize)
                } else {
                    let target = Self.visible(base).count + (base.filter.search.isEmpty ? 1 : searchBatch)
                    var changed = false
                    repeat {
                        changed = try await readPage(&next, gen: gen)
                        if changed { break }
                    } while next.hasMore && Self.visible(next).count < target
                    if changed {
                        next = try await rebuild(base, gen: gen, additional: pageSize)
                    }
                }
                guard gen == generation else { return }
                if before != mutations { continue }
                commit(next)
                return
            }
            state.dirty = true
            loadError = Self.changedError
            retryFull = false
        } catch {
            guard gen == generation else { return }
            let mapped = SpoolmanError.from(transport: error)
            loadError = mapped == .cancelled ? Self.interruptedError : mapped
            retryFull = false
        }
    }

    public func retry() async {
        if needsReset || !isLoaded {
            _ = try? await restart(full: !isLoaded || retryFull, debounce: false)
        } else if retryFull || !state.hasMore {
            _ = try? await restart(full: true, debounce: false)
        } else {
            await loadMore()
        }
    }

    private func restart(full: Bool, debounce: Bool) async throws {
        try await beginRestart(full: full, debounce: debounce).value
    }

    private func beginRestart(full: Bool, debounce: Bool) -> Task<Void, Error> {
        started = true
        generation += 1
        let gen = generation
        isReloading = true
        isLoadingMore = false
        fullReload = full
        loadError = nil
        journal = []
        let task = Task { @MainActor in
            try await self.performRestart(full: full, debounce: debounce, gen: gen)
        }
        return task
    }

    private func performRestart(full: Bool, debounce: Bool, gen: Int) async throws {
        defer {
            if gen == generation {
                isReloading = false
                fullReload = false
                journal = []
                revision += 1
            }
        }
        do {
            guard gen == generation else { return }
            if debounce {
                try await Task.sleep(for: searchDelay)
                guard gen == generation else { return }
            }
            var conflicts = 0
            while true {
                let before = mutations
                let probe = full ? try await fetch(.probe(pageSize: pageSize)) : nil
                guard gen == generation else { return }
                let requested = filter
                var next: State
                if let probe, Self.isComplete(probe, pageSize: pageSize) {
                    next = State()
                    next.items = probe.items
                    next.filter = requested
                    next.offset = probe.items.count
                    next.total = Self.valid(probe.totalCount) ?? probe.items.count
                } else {
                    next = try await firstPage(requested, probe: probe, gen: gen)
                    guard gen == generation else { return }
                }
                if requested != filter { continue }

                if before != mutations {
                    conflicts += 1
                    if conflicts < 3 { continue }
                    for change in journal {
                        switch change {
                        case .upsert(let spool):
                            if next.isPaged {
                                Self.apply(spool, to: &next)
                            } else if let index = next.items.firstIndex(where: { $0.id == spool.id }) {
                                next.items[index] = spool
                            } else {
                                next.items.insert(spool, at: 0)
                            }
                        case .remove(let id):
                            next.items.removeAll { $0.id == id }
                        }
                    }
                    next.dirty = next.isPaged
                }

                if let probe {
                    serverCount = Self.valid(probe.totalCount) ?? probe.items.count
                    for spool in probe.items { maxID = max(maxID, spool.id) }
                }
                if next.isPaged {
                    retain(state.items)
                } else {
                    retained = [:]
                }
                needsReset = false
                retryFull = false
                isLoaded = true
                commit(next)
                return
            }
        } catch {
            guard gen == generation else { return }
            let mapped = SpoolmanError.from(transport: error)
            if state.isPaged || needsReset {
                loadError = mapped == .cancelled ? Self.interruptedError : mapped
                retryFull = full
            }
            throw mapped
        }
    }

    private func firstPage(_ filter: SpoolFilter, probe: ListPage<Spool>?, gen: Int) async throws -> State {
        var materials: [String] = []
        var vendors: [Vendor] = []
        if let material = filter.material, !material.isEmpty {
            materials = try await client.materials()
            guard gen == generation else { throw CancellationError() }
        }
        if filter.vendor != nil {
            vendors = try await client.vendors().items
            guard gen == generation else { throw CancellationError() }
        }

        var next = State()
        next.isPaged = true
        next.filter = filter
        next.request = SpoolPagingRequest.make(filter: filter, pageSize: pageSize,
                                               materials: materials, vendors: vendors)
        if let probe, next.request == .probe(pageSize: pageSize) {
            consume(probe.items, into: &next)
            Self.finish(page: probe, consumed: probe.items.count, requested: pageSize, state: &next)
        } else {
            _ = try await readPage(&next, gen: gen)
        }

        let target = filter.search.isEmpty ? 1 : searchBatch
        var changedWhileScanning = false
        while next.hasMore && Self.visible(next).count < target {
            if try await readPage(&next, gen: gen) {
                changedWhileScanning = true
                break
            }
        }
        if changedWhileScanning {
            next = try await rebuild(next, gen: gen, additional: 0)
        }
        return next
    }

    private var searchBatch: Int { min(pageSize, 20) }

    // MARK: Pages

    /// Lets tests hold a response to exercise overlapping loads.
    var afterFetch: ((SpoolPagingRequest) async -> Void)?

    private func fetch(_ request: SpoolPagingRequest) async throws -> ListPage<Spool> {
        let page = try await client.spoolPage(request)
        if let afterFetch { await afterFetch(request) }
        return page
    }


    /// Reads one page, checking the previous page's last row. Returns true when the server's
    /// list moved, in which case the caller reloads from the beginning.
    private func readPage(_ s: inout State, gen: Int) async throws -> Bool {
        guard gen == generation else { throw CancellationError() }
        var request = s.request
        let overlapping = s.offset > 0 && s.anchor != nil
        request.query.offset = overlapping ? s.offset - 1 : s.offset
        request.query.limit = overlapping ? pageSize + 1 : pageSize
        let page = try await fetch(request)
        guard gen == generation else { throw CancellationError() }

        var rows = page.items
        if overlapping {
            guard let anchor = s.anchor, let first = rows.first, first.id == anchor.id else { return true }
            if let old = s.total, let new = Self.valid(page.totalCount), old != new { return true }
            if first != anchor {
                var serverFilter = s.filter
                serverFilter.search = ""
                if serverFilter.matches(first) != serverFilter.matches(anchor)
                    || !s.filter.sort.sameKey(first, anchor) {
                    return true
                }
                if let index = s.items.firstIndex(where: { $0.id == first.id }) {
                    if s.filter.matches(first) {
                        s.items[index] = first
                    } else {
                        return true
                    }
                } else if s.filter.matches(first) {
                    return true
                }
            }
            rows = Array(rows.dropFirst())
        }
        var ids = s.seen
        for row in rows {
            if !ids.insert(row.id).inserted { return true }
        }
        consume(rows, into: &s)
        Self.finish(page: page, consumed: rows.count, requested: request.query.limit ?? pageSize, state: &s)
        return false
    }

    private func consume(_ rows: [Spool], into s: inout State) {
        for row in rows {
            maxID = max(maxID, row.id)
            if s.seen.insert(row.id).inserted, s.filter.matches(row) {
                s.items.append(row)
            }
        }
        s.offset += rows.count
        if let last = rows.last { s.anchor = last }
    }

    private static func finish(page: ListPage<Spool>, consumed: Int, requested: Int, state s: inout State) {
        s.total = valid(page.totalCount) ?? s.total
        if consumed == 0 {
            s.hasMore = false
        } else if let total = valid(page.totalCount) {
            s.hasMore = s.offset < total
        } else {
            s.hasMore = page.items.count >= requested
        }
    }

    /// Reloads the loaded window plus more rows, replacing it in one step.
    private func rebuild(_ base: State, gen: Int, additional: Int) async throws -> State {
        let wanted = base.offset + additional
        for _ in 0..<3 {
            var fresh = State()
            fresh.isPaged = true
            fresh.filter = base.filter
            fresh.request = base.request
            var changed = false
            let target = base.isPaged && additional == 0
                ? (base.filter.search.isEmpty ? 1 : searchBatch)
                : Self.visible(base).count + (base.filter.search.isEmpty ? 1 : searchBatch)
            repeat {
                changed = try await readPage(&fresh, gen: gen)
                if changed { break }
            } while fresh.hasMore && (fresh.offset < wanted || Self.visible(fresh).count < target
                                      || Self.visible(fresh).isEmpty)
            if !changed { return fresh }
        }
        throw Self.changedError
    }

    private func clearForFilterChange() {
        retain(state.items)
        var empty = State()
        empty.isPaged = true
        empty.filter = filter
        needsReset = true
        commit(empty)
    }

    private func commit(_ next: State) {
        state = next
    }

    // MARK: Local changes

    public func upsert(_ spool: Spool) {
        if !state.isPaged {
            if let index = state.items.firstIndex(where: { $0.id == spool.id }) {
                guard state.items[index] != spool else { return }
                state.items[index] = spool
            } else {
                state.items.insert(spool, at: 0)
                if isLoaded { serverCount += 1 }
            }
            record(.upsert(spool))
            return
        }

        opened.removeAll { $0 == spool.id }
        opened.append(spool.id)
        if opened.count > 50 { opened.removeFirst(opened.count - 50) }

        let previous = state.items.first { $0.id == spool.id } ?? retained[spool.id]
        if previous == spool {
            if !state.items.contains(where: { $0.id == spool.id }) { retained[spool.id] = spool }
            return
        }

        let isNew = spool.id > maxID
        if isNew {
            maxID = spool.id
            serverCount += 1
        }
        if !state.items.contains(where: { $0.id == spool.id }) {
            var serverFilter = state.filter
            serverFilter.search = ""
            let was = previous.map { serverFilter.matches($0) } ?? false
            if (previous != nil || isNew), was != serverFilter.matches(spool), let total = state.total {
                state.total = max(0, total + (was ? -1 : 1))
            }
        }
        Self.apply(spool, to: &state)
        if state.items.contains(where: { $0.id == spool.id }) {
            retained[spool.id] = nil
        } else {
            retain([spool])
        }
        record(.upsert(spool))
        revision += 1
    }

    public func remove(_ id: Int) {
        let known = state.items.first { $0.id == id } ?? retained[id]
        state.items.removeAll { $0.id == id }
        retained[id] = nil
        opened.removeAll { $0 == id }

        if state.isPaged {
            serverCount = max(0, serverCount - 1)
            if let known {
                var serverFilter = state.filter
                serverFilter.search = ""
                if serverFilter.matches(known), let total = state.total {
                    state.total = max(0, total - 1)
                }
            }
            if state.hasMore || needsReset {
                state.dirty = true
            }
            revision += 1
        } else if known != nil {
            serverCount = max(0, serverCount - 1)
        }
        if known != nil || state.isPaged || isReloading {
            record(.remove(id))
        }
    }

    /// Takes over edits made directly to a mirrored copy of the list.
    public func synchronize(_ external: [Spool]) {
        guard external != state.items else { return }
        if external.map(\.id) == state.items.map(\.id) {
            let old = state.items
            state.items = external
            if state.isPaged {
                for (a, b) in zip(old, external) where a != b {
                    var serverFilter = state.filter
                    serverFilter.search = ""
                    if serverFilter.matches(a) != serverFilter.matches(b)
                        || !state.filter.sort.sameKey(a, b) {
                        state.dirty = state.hasMore
                    }
                }
                state.items = external.filter { state.filter.matches($0) }
            }
        } else {
            state.items = external
            state.dirty = state.isPaged && state.hasMore
        }
    }

    private func record(_ change: Change) {
        mutations += 1
        if isReloading { journal.append(change) }
    }

    private static func apply(_ spool: Spool, to s: inout State) {
        let index = s.items.firstIndex { $0.id == spool.id }
        let old = index.map { s.items[$0] }
        var serverFilter = s.filter
        serverFilter.search = ""
        let matches = s.filter.matches(spool)

        if let index, let old {
            if matches && s.filter.sort.sameKey(old, spool) {
                s.items[index] = spool
                return
            }
            s.items.remove(at: index)
            let wasServer = serverFilter.matches(old)
            let isServer = serverFilter.matches(spool)
            if wasServer != isServer, let total = s.total {
                s.total = max(0, total + (isServer ? 1 : -1))
            }
            if wasServer != isServer || !s.filter.sort.sameKey(old, spool) {
                if s.hasMore { s.dirty = true }
            }
        } else {
            if s.hasMore { s.dirty = true }
            // A spool that has not been scanned yet will arrive with a later page.
        }

        guard matches else { return }
        if s.hasMore {
            guard let anchor = s.anchor,
                  s.filter.sort.areInIncreasingOrder(spool, anchor) else {
                // If it is the anchor itself, keep it in the list.
                if s.anchor?.id == spool.id {
                    s.items.append(spool)
                }
                return
            }
        }
        if let place = s.items.firstIndex(where: { s.filter.sort.areInIncreasingOrder(spool, $0) }) {
            s.items.insert(spool, at: place)
        } else {
            s.items.append(spool)
        }
    }

    // MARK: Helpers

    private static let changedError = SpoolmanError.server(409, "The spool list changed while loading. Try again.")
    private static let interruptedError = SpoolmanError.server(409, "Loading was interrupted. Try again.")

    private static func valid(_ total: Int?) -> Int? {
        guard let total, total >= 0 else { return nil }
        return total
    }

    private static func isComplete(_ page: ListPage<Spool>, pageSize: Int) -> Bool {
        if let total = valid(page.totalCount) {
            return page.items.count >= total
        }
        return page.items.count < pageSize
    }

    private static func normalized(_ filter: SpoolFilter) -> SpoolFilter {
        var result = filter
        result.search = filter.search.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return result
    }

    private static func visible(_ s: State) -> [Spool] {
        guard s.isPaged else { return s.filter.apply(s.items) }
        let items = s.items.filter { s.filter.matches($0) }
        guard s.filter.sort == .location else { return items }
        // Spoolman sorts an empty-string location first; the app puts every spool without a
        // location at the end.
        let located = items.filter { !($0.location ?? "").isEmpty }
        if s.hasMore { return located }
        let unlocated = items.filter { ($0.location ?? "").isEmpty }.sorted { $0.id > $1.id }
        return located + unlocated
    }

    private func retain(_ spools: [Spool]) {
        guard !spools.isEmpty else { return }
        for spool in spools { retained[spool.id] = spool }
        // Bound the cache used by detail screens.
        if retained.count > 500 {
            let current = Set(spools.suffix(450).map(\.id)).union(opened)
            retained = retained.filter { current.contains($0.key) }
        }
    }
}
