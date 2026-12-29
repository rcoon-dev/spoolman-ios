// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Sends the list's search, filters, and sort to the pager.
struct SpoolPagingFilterModifier: ViewModifier {
    let filter: SpoolFilter
    @Environment(ServerConnection.self) private var connection

    func body(content: Content) -> some View {
        content
            .onChange(of: ObjectIdentifier(connection), initial: true) {
                connection.paging.changeFilter(filter)
            }
            .onChange(of: filter) { _, newFilter in
                connection.paging.changeFilter(newFilter, debounceSearch: true)
            }
    }
}

/// The end of a paged list: loads the next page when it appears.
struct SpoolPagingFooter: View {
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        let pager = connection.paging
        if let error = pager.loadError {
            VStack(alignment: .leading, spacing: 8) {
                Text(error.userMessage)
                    .foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { await pager.retry() }
                }
                .buttonStyle(.borderless)
            }
        } else if pager.hasMore {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading more spools")
            .task(id: Trigger(revision: pager.revision, reloading: pager.isReloading)) {
                if !pager.isReloading && pager.loadError == nil {
                    await pager.loadMore()
                }
            }
        }
    }

    private struct Trigger: Hashable {
        var revision: Int
        var reloading: Bool
    }
}
