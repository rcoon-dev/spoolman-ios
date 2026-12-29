// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// What the catalog editor sheet opens.
struct CatalogEditorTarget: Identifiable {
    enum Kind {
        case newFilament(vendorID: Int?)
        case newVendor
        case filament(Filament)
        case vendor(Vendor)
    }

    let id = UUID()
    let kind: Kind
}

struct CatalogEditorSheet: View {
    let target: CatalogEditorTarget
    var onSaved: (CatalogItem) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            switch target.kind {
            case .newFilament(let vendorID):
                CatalogFilamentEditView(draft: CatalogFilamentDraft(vendorID: vendorID), onSaved: onSaved)
            case .newVendor:
                CatalogVendorEditView(draft: CatalogVendorDraft(), onSaved: onSaved)
            case .filament(let filament):
                CatalogFilamentEditView(draft: CatalogFilamentDraft(filament), onSaved: onSaved)
            case .vendor(let vendor):
                CatalogVendorEditView(draft: CatalogVendorDraft(vendor), onSaved: onSaved)
            }
        }
    }
}

/// Filaments: searchable, filterable, sortable. Selects on iPad; pushes on iPhone.
struct CatalogFilamentListView: View {
    var selection: Binding<CatalogItem?>?
    @Environment(ServerConnection.self) private var connection
    @State private var editor: CatalogEditorTarget?
    @State private var deletion: CatalogDetailObserver?

    private var catalog: CatalogListObserver { connection.catalogList }

    var body: some View {
        let visible = catalog.filamentFilter.apply(connection.filaments)
        list(visible)
            .navigationTitle("Filaments")
            .searchable(text: binding(\.search), prompt: "Name, vendor, material, colour")
            .refreshable { await connection.catalogRefresh() }
            .task { await connection.catalogRefresh() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Filament", systemImage: "plus") {
                        editor = CatalogEditorTarget(kind: .newFilament(vendorID: nil))
                    }
                    .keyboardShortcut("n", modifiers: .command)
                }
                ToolbarItem(placement: .secondaryAction) { filterMenu }
                ToolbarItem(placement: .topBarLeading) { ServerSwitcher() }
            }
            .sheet(item: $editor) { target in
                CatalogEditorSheet(target: target) { item in open(item) }
            }
            .modifier(CatalogDeletionDialog(model: deletion, showsErrors: true) { item in
                if selection?.wrappedValue == item { selection?.wrappedValue = nil }
            })
    }

    private func binding<T>(_ keyPath: WritableKeyPath<CatalogFilamentFilter, T>) -> Binding<T> {
        Binding(
            get: { connection.catalogList.filamentFilter[keyPath: keyPath] },
            set: { connection.catalogList.filamentFilter[keyPath: keyPath] = $0 })
    }

    @ViewBuilder
    private func list(_ visible: [Filament]) -> some View {
        if let selection {
            List(selection: selection) { rows(visible) }
                .navigationDestination(for: CatalogItem.self) { item in
                    CatalogDetailView(item: item)
                }
        } else {
            List { rows(visible) }
                .navigationDestination(for: CatalogItem.self) { item in
                    CatalogDetailView(item: item)
                }
        }
    }

    @ViewBuilder
    private func rows(_ visible: [Filament]) -> some View {
        CatalogLoadStatus()
        if catalog.filamentFilter.isFiltering {
            Section {
                Button("Clear filters", systemImage: "line.3.horizontal.decrease.circle") {
                    connection.catalogList.filamentFilter.clear()
                }
            }
        }
        Section {
            ForEach(visible) { filament in
                NavigationLink(value: CatalogItem.filament(filament.id)) {
                    CatalogFilamentRow(filament: filament)
                }
                .catalogActions(
                    edit: { editor = CatalogEditorTarget(kind: .filament(filament)) },
                    delete: { requestDelete(.filament(filament.id)) })
            }
        } footer: {
            if !visible.isEmpty {
                Text(CatalogCount.text(visible.count, "filament"))
            }
        }
        if visible.isEmpty {
            if connection.filaments.isEmpty {
                if catalog.loaded {
                    ContentUnavailableView {
                        Label("No filaments yet", systemImage: "circle.hexagongrid")
                    } description: {
                        Text("Add a filament to use it for your spools.")
                    } actions: {
                        Button("Add Filament") {
                            editor = CatalogEditorTarget(kind: .newFilament(vendorID: nil))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                ContentUnavailableView("No matching filaments",
                                       systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("Try another search or clear the filters."))
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var filterMenu: some View {
        let materials = CatalogFilamentFilter.materials(connection.filaments)
        let vendors = connection.vendors.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let active = connection.catalogList.filamentFilter.isFiltering
        return Menu {
            Picker("Sort", selection: binding(\.sort)) {
                ForEach(CatalogFilamentSort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            }
            if !materials.isEmpty {
                Picker("Material", selection: binding(\.material)) {
                    Text("Any material").tag(String?.none)
                    ForEach(materials, id: \.self) { material in
                        Text(material).tag(Optional(material))
                    }
                }
                .pickerStyle(.menu)
            }
            if !vendors.isEmpty {
                Picker("Vendor", selection: binding(\.vendorID)) {
                    Text("Any vendor").tag(Int?.none)
                    Text("No vendor").tag(Optional(-1))
                    ForEach(vendors) { vendor in
                        Text(vendor.name).tag(Optional(vendor.id))
                    }
                }
                .pickerStyle(.menu)
            }
        } label: {
            Label("Sort and filter", systemImage: active
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
    }

    private func requestDelete(_ item: CatalogItem) {
        let model = CatalogDetailObserver.make(item, connection: connection)
        deletion = model
        Task { await model.prepareDelete(client: connection.client) }
    }

    private func open(_ item: CatalogItem) {
        if let selection {
            selection.wrappedValue = item
        }
    }
}

/// Vendors: searchable and sortable, with the number of filaments each has.
struct CatalogVendorListView: View {
    var selection: Binding<CatalogItem?>?
    @Environment(ServerConnection.self) private var connection
    @State private var editor: CatalogEditorTarget?
    @State private var deletion: CatalogDetailObserver?

    private var catalog: CatalogListObserver { connection.catalogList }

    var body: some View {
        let counts = CatalogVendorFilter.filamentCounts(connection.filaments)
        let visible = catalog.vendorFilter.apply(connection.vendors, filaments: connection.filaments)
        list(visible, counts: counts)
            .navigationTitle("Vendors")
            .searchable(text: search, prompt: "Vendor, comment, filament")
            .refreshable { await connection.catalogRefresh() }
            .task { await connection.catalogRefresh() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Vendor", systemImage: "plus") {
                        editor = CatalogEditorTarget(kind: .newVendor)
                    }
                    .keyboardShortcut("n", modifiers: .command)
                }
                ToolbarItem(placement: .secondaryAction) {
                    Menu {
                        Picker("Sort", selection: sort) {
                            ForEach(CatalogVendorSort.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem(placement: .topBarLeading) { ServerSwitcher() }
            }
            .sheet(item: $editor) { target in
                CatalogEditorSheet(target: target) { item in
                    if let selection { selection.wrappedValue = item }
                }
            }
            .modifier(CatalogDeletionDialog(model: deletion, showsErrors: true) { item in
                if selection?.wrappedValue == item { selection?.wrappedValue = nil }
            })
    }

    private var search: Binding<String> {
        Binding(get: { connection.catalogList.vendorFilter.search },
                set: { connection.catalogList.vendorFilter.search = $0 })
    }

    private var sort: Binding<CatalogVendorSort> {
        Binding(get: { connection.catalogList.vendorFilter.sort },
                set: { connection.catalogList.vendorFilter.sort = $0 })
    }

    @ViewBuilder
    private func list(_ visible: [Vendor], counts: [Int: Int]) -> some View {
        if let selection {
            List(selection: selection) { rows(visible, counts: counts) }
                .navigationDestination(for: CatalogItem.self) { item in
                    CatalogDetailView(item: item)
                }
        } else {
            List { rows(visible, counts: counts) }
                .navigationDestination(for: CatalogItem.self) { item in
                    CatalogDetailView(item: item)
                }
        }
    }

    @ViewBuilder
    private func rows(_ visible: [Vendor], counts: [Int: Int]) -> some View {
        CatalogLoadStatus()
        Section {
            ForEach(visible) { vendor in
                NavigationLink(value: CatalogItem.vendor(vendor.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(vendor.name).font(.headline)
                        Text(CatalogCount.text(counts[vendor.id] ?? 0, "filament"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .catalogActions(
                    edit: { editor = CatalogEditorTarget(kind: .vendor(vendor)) },
                    delete: { requestDelete(.vendor(vendor.id)) })
            }
        } footer: {
            if !visible.isEmpty {
                Text(CatalogCount.text(visible.count, "vendor"))
            }
        }
        if visible.isEmpty {
            if connection.vendors.isEmpty {
                if catalog.loaded {
                    ContentUnavailableView {
                        Label("No vendors yet", systemImage: "building.2")
                    } description: {
                        Text("Add the manufacturers of your filaments.")
                    } actions: {
                        Button("Add Vendor") { editor = CatalogEditorTarget(kind: .newVendor) }
                            .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                ContentUnavailableView.search(text: catalog.vendorFilter.search)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func requestDelete(_ item: CatalogItem) {
        let model = CatalogDetailObserver.make(item, connection: connection)
        deletion = model
        Task { await model.prepareDelete(client: connection.client) }
    }
}

struct CatalogFilamentRow: View {
    let filament: Filament
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        HStack(spacing: 12) {
            FilamentSwatch(filament: filament, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(filament.catalogName).font(.headline).lineLimit(2)
                HStack(spacing: 4) {
                    Text(filament.vendor?.name ?? "No vendor")
                    Text("·")
                    Text(filament.materialSummary)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let price = filament.price {
                Text(connection.price(price)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct CatalogLoadStatus: View {
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        let catalog = connection.catalogList
        if let error = catalog.error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                Button("Try Again") {
                    Task { await connection.catalogRefresh() }
                }
            }
        } else if catalog.loading && !catalog.loaded {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
    }
}

private extension View {
    func catalogActions(edit: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        self
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                Button("Edit", systemImage: "pencil", action: edit).tint(.blue)
            }
            .contextMenu {
                Button("Edit", systemImage: "pencil", action: edit)
                Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
            }
    }
}
