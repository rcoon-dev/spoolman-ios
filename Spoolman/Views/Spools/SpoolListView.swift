// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Spools on the server, searched, filtered, and sorted; large servers load a page at a time.
///
/// With a `selection` binding (iPad sidebar) rows select; without one (iPhone) they push the
/// detail.
struct SpoolListView: View {
    var selection: Binding<Int?>?
    @Environment(ServerConnection.self) private var connection
    @State private var filter = SpoolFilter()
    @SceneStorage("spoolSort") private var sort: SpoolSort = .newest
    @SceneStorage("showArchived") private var showArchived = false
    @State private var creating = false
    @State private var scanning = false
    @State private var deleting: Spool?

    var body: some View {
        let visible = connection.paging.visible(currentFilter)
        list(visible)
            .overlay { emptyState(visible) }
            .navigationTitle("Spools")
            .searchable(text: $filter.search, prompt: "Filament, vendor, location, lot")
            .refreshable { await connection.refreshAll() }
            .modifier(SpoolPagingFilterModifier(filter: currentFilter))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Scan Label", systemImage: "qrcode.viewfinder") { scanning = true }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Spool", systemImage: "plus") { creating = true }
                        .keyboardShortcut("n", modifiers: .command)
                }
                ToolbarItem(placement: .secondaryAction) { filterMenu }
                ToolbarItem(placement: .topBarLeading) { ServerSwitcher() }
            }
            .confirmationDialog(
                "Delete spool #\(deleting?.id ?? 0)?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible, presenting: deleting
            ) { spool in
                Button("Delete Spool", role: .destructive) {
                    Task {
                        if await connection.delete(spool), selection?.wrappedValue == spool.id {
                            selection?.wrappedValue = nil
                        }
                    }
                }
            } message: { spool in
                Text("\(spool.filament.displayName) will be removed from \(connection.server.name) and can't be undone. Archive it instead to keep its history.")
            }
            .sheet(isPresented: $creating) {
                NavigationStack { CreateSpoolView { created in select(created.id) } }
            }
            .sheet(isPresented: $scanning) {
                ScanLabelView()
            }
    }

    private var currentFilter: SpoolFilter {
        var value = filter
        value.sort = sort
        value.showArchived = showArchived
        return value
    }

    @ViewBuilder
    private func list(_ visible: [Spool]) -> some View {
        if let selection {
            List(selection: selection) {
                rows(visible)
            }
        } else {
            List {
                rows(visible)
            }
            .navigationDestination(for: Int.self) { id in SpoolDetailView(spoolID: id) }
        }
    }

    @ViewBuilder
    private func rows(_ visible: [Spool]) -> some View {
        if filter.isFiltering {
            Section {
                Button("Clear filters", systemImage: "line.3.horizontal.decrease.circle") {
                    filter = SpoolFilter()
                }
            }
        }
        Section {
            ForEach(visible) { spool in
                NavigationLink(value: spool.id) {
                    SpoolRow(spool: spool)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = spool }
                    Button(spool.archived ? "Restore" : "Archive",
                           systemImage: spool.archived ? "tray.and.arrow.up" : "archivebox") {
                        Task { await connection.setArchived(spool, !spool.archived) }
                    }
                    .tint(.orange)
                }
                .contextMenu {
                    Button(spool.archived ? "Restore from Archive" : "Archive",
                           systemImage: spool.archived ? "tray.and.arrow.up" : "archivebox") {
                        Task { await connection.setArchived(spool, !spool.archived) }
                    }
                    Button("Delete Spool…", systemImage: "trash", role: .destructive) { deleting = spool }
                }
            }
            if connection.paging.isPaged && (connection.paging.hasMore || connection.paging.loadError != nil) {
                SpoolPagingFooter()
            }
        } footer: {
            if !visible.isEmpty {
                Text(connection.paging.footer(for: visible))
            }
        }
    }

    @ViewBuilder
    private func emptyState(_ visible: [Spool]) -> some View {
        if !connection.spoolsLoaded {
            if connection.isRefreshing { ProgressView() }
        } else if connection.paging.isPaged && visible.isEmpty && (connection.paging.isReloading
                    || connection.paging.isPending(currentFilter) || connection.paging.loadError != nil) {
            if let error = connection.paging.loadError {
                ContentUnavailableView {
                    Label("Couldn’t load spools", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.userMessage)
                } actions: {
                    Button("Try Again") { Task { await connection.paging.retry() } }
                }
            } else {
                ProgressView()
            }
        } else if connection.spools.isEmpty && !connection.paging.isPaged {
            ContentUnavailableView {
                Label("No spools yet", systemImage: "circle.circle")
            } description: {
                Text("Add a spool to start tracking filament on \(connection.server.name).")
            } actions: {
                Button("Add Spool") { creating = true }.buttonStyle(.borderedProminent)
            }
        } else if visible.isEmpty {
            if filter.search.isEmpty {
                ContentUnavailableView("No matching spools", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text(showArchived ? "Try other filters." : "Archived spools are hidden."))
            } else {
                ContentUnavailableView.search(text: filter.search)
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Sort", selection: $sort) {
                ForEach(SpoolSort.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show archived", systemImage: "archivebox", isOn: $showArchived)
            if !vendorNames.isEmpty {
                Picker("Vendor", selection: $filter.vendor) {
                    Text("Any vendor").tag(String?.none)
                    ForEach(vendorNames, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
            }
            if !connection.materials.isEmpty {
                Picker("Material", selection: $filter.material) {
                    Text("Any material").tag(String?.none)
                    ForEach(connection.materials, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
            }
            if !connection.locations.isEmpty {
                Picker("Location", selection: $filter.location) {
                    Text("Any location").tag(String?.none)
                    Text("No location").tag(Optional(""))
                    ForEach(connection.locations, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            Label("Sort and filter", systemImage: filter.isFiltering || showArchived
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
    }

    private func select(_ id: Int) {
        selection?.wrappedValue = id
    }

    /// Vendors on the saved list and on the loaded spools, so the filter works before the catalog returns.
    private var vendorNames: [String] {
        let names = connection.vendors.map(\.name)
            + connection.spools.compactMap { $0.filament.vendor?.name }
        return Array(Set(names.filter { !$0.isEmpty }))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
