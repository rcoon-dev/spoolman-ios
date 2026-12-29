// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// State of the external filament picker. Only the latest search may change the results.
@MainActor
public final class ExternalFilamentSearchModel {
    public enum State: Equatable, Sendable {
        case idle
        case loading
        case results
        case empty
        case failed(String)
    }

    public private(set) var state: State = .idle { didSet { onChange?() } }
    public private(set) var items: [ExternalFilament] = [] { didSet { onChange?() } }
    public private(set) var totalCount: Int? { didSet { onChange?() } }
    public private(set) var hasMore = false { didSet { onChange?() } }
    public private(set) var isLoadingMore = false { didSet { onChange?() } }
    public private(set) var loadMoreError: String? { didSet { onChange?() } }
    /// Shown before a search when the catalog could not be reached on opening.
    public private(set) var availabilityError: String? { didSet { onChange?() } }

    /// Called after visible state changes, so the app can redraw.
    public var onChange: (@MainActor () -> Void)?
    private let client: SpoolmanClient
    private var generation = 0
    private var query = ""
    private var offset = 0
    public let pageSize: Int

    public init(client: SpoolmanClient, pageSize: Int = 30) {
        self.client = client
        self.pageSize = min(100, max(1, pageSize))
    }

    /// On opening, tell the user right away if the catalog is disabled or unavailable.
    public func checkAvailability() async {
        do {
            try await client.checkExternalCatalog()
            if !Task.isCancelled { availabilityError = nil }
        } catch {
            let message = Self.message(error)
            if !Task.isCancelled, let message { availabilityError = message }
        }
    }

    /// Searches after an optional debounce. Call again with the same text to retry.
    public func search(_ text: String, debounce: Duration = .zero) async {
        generation += 1
        let current = generation
        query = ExternalFilamentSearch.normalized(text)
        items = []
        totalCount = nil
        hasMore = false
        isLoadingMore = false
        loadMoreError = nil
        offset = 0
        guard !query.isEmpty else {
            state = .idle
            return
        }
        state = .loading
        do {
            if debounce > .zero { try await Task.sleep(for: debounce) }
            try Task.checkCancellation()
            let page = try await client.searchExternalFilaments(query, limit: pageSize, offset: 0)
            guard current == generation else { return }
            try Task.checkCancellation()
            append(page, limit: pageSize)
            availabilityError = nil
            state = items.isEmpty ? .empty : .results
        } catch {
            guard current == generation else { return }
            if let message = Self.message(error), !Task.isCancelled {
                state = .failed(message)
            } else {
                state = .idle
            }
        }
    }

    private var lastRetry = 0

    /// Debounced search for the screen. Returning to the list from a chosen filament keeps
    /// the results already loaded.
    public func update(search text: String, force retry: Int = 0) async {
        let same = ExternalFilamentSearch.normalized(text) == query
        if same, retry == lastRetry, state == .results || state == .empty { return }
        lastRetry = retry
        await self.search(text, debounce: .milliseconds(retry == 0 ? 300 : 0))
    }

    public func loadMore() async {
        guard hasMore, !isLoadingMore, state == .results else { return }
        let current = generation
        isLoadingMore = true
        loadMoreError = nil
        defer { if current == generation { isLoadingMore = false } }
        do {
            let page = try await client.searchExternalFilaments(query, limit: pageSize, offset: offset)
            guard current == generation, !Task.isCancelled else { return }
            append(page, limit: pageSize)
        } catch {
            guard current == generation else { return }
            loadMoreError = Self.message(error)
        }
    }

    private func append(_ page: ListPage<ExternalFilament>, limit: Int) {
        var seen = Set(items.map(\.id))
        for item in page.items where seen.insert(item.id).inserted {
            items.append(item)
        }
        offset += page.items.count
        if let total = page.totalCount { totalCount = total }
        if page.items.isEmpty {
            hasMore = false
        } else if let total = page.totalCount {
            hasMore = offset < total
        } else {
            hasMore = page.items.count == limit
        }
    }

    static func message(_ error: Error) -> String? {
        if let error = error as? ExternalCatalogUnavailable { return error.message }
        let mapped = SpoolmanError.from(transport: error)
        if mapped == .cancelled || Task.isCancelled { return nil }
        switch mapped {
        case .unreachable, .decoding:
            return mapped.userMessage + " You can go back and enter the filament yourself."
        default:
            return mapped.userMessage
        }
    }
}
