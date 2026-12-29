// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Creates the detail state once the environment is available.
struct CatalogDetailView: View {
    let item: CatalogItem
    var onDeleted: (() -> Void)?
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        CatalogDetailContent(item: item, connection: connection, onDeleted: onDeleted)
            .id(item)
    }
}

private struct CatalogDetailContent: View {
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var model: CatalogDetailObserver
    @State private var editor: CatalogEditorTarget?
    @State private var extraEditor: ExtraTarget?
    let onDeleted: (() -> Void)?

    init(item: CatalogItem, connection: ServerConnection, onDeleted: (() -> Void)?) {
        _model = State(initialValue: CatalogDetailObserver.make(item, connection: connection))
        self.onDeleted = onDeleted
    }

    private var filament: Filament? {
        guard case .filament(let id) = model.item else { return nil }
        return connection.filaments.first { $0.id == id } ?? model.filament
    }

    private var vendor: Vendor? {
        guard case .vendor(let id) = model.item else { return nil }
        return connection.vendors.first { $0.id == id } ?? model.vendor
    }

    private var title: String {
        if let filament { return filament.catalogName }
        if let vendor { return vendor.name }
        return model.name
    }

    private var exists: Bool {
        !model.missing && (filament != nil || vendor != nil)
    }

    var body: some View {
        Group {
            if model.missing {
                ContentUnavailableView("\(model.item.title) not found", systemImage: "questionmark.circle",
                                       description: Text("This \(model.item.noun) is no longer on \(connection.server.name)."))
            } else if let filament {
                List {
                    filamentSections(filament)
                    relatedSection
                    CatalogExtraFieldsSection(item: model.item, values: filament.extra) {
                        extraEditor = .filament(filament.id)
                    }
                    deleteSection
                }
            } else if let vendor {
                List {
                    vendorSection(vendor)
                    relatedSection
                    CatalogExtraFieldsSection(item: model.item, values: vendor.extra) {
                        extraEditor = .vendor(vendor.id)
                    }
                    deleteSection
                }
            } else if let error = model.error {
                ContentUnavailableView {
                    Label("Couldn't load \(model.item.noun)", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await reload() } }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { edit() }
                    .disabled(!exists || model.deleting)
            }
            if let vendor {
                ToolbarItem(placement: .secondaryAction) {
                    Button("Add Filament for This Vendor", systemImage: "plus") {
                        editor = CatalogEditorTarget(kind: .newFilament(vendorID: vendor.id))
                    }
                }
            }
        }
        .sheet(item: $editor) { target in
            CatalogEditorSheet(target: target) { _ in
                Task { await reload() }
            }
        }
        .sheet(item: $extraEditor, onDismiss: { Task { await reload() } }) { target in
            NavigationStack {
                EditExtraFieldsView(target: target)
            }
        }
        .modifier(CatalogDeletionDialog(model: model) { _ in
            if let onDeleted {
                onDeleted()
            } else {
                dismiss()
            }
        })
    }

    private func reload() async {
        await model.load(client: connection.client)
        if model.missing {
            if let id = currentCachedID() { connection.catalogDeleted(id) }
            return
        }
        guard model.error == nil else { return }
        if let fresh = model.filament, fresh != connection.filaments.first(where: { $0.id == fresh.id }) {
            connection.catalogSaved(fresh, affectsSpools: true)
        } else if let fresh = model.vendor, fresh != connection.vendors.first(where: { $0.id == fresh.id }) {
            connection.catalogSaved(fresh, affectsFilaments: true)
        }
    }

    private func currentCachedID() -> CatalogItem? {
        switch model.item {
        case .filament(let id):
            return connection.filaments.contains(where: { $0.id == id }) ? model.item : nil
        case .vendor(let id):
            return connection.vendors.contains(where: { $0.id == id }) ? model.item : nil
        }
    }

    private func edit() {
        if let filament {
            editor = CatalogEditorTarget(kind: .filament(filament))
        } else if let vendor {
            editor = CatalogEditorTarget(kind: .vendor(vendor))
        }
    }

    @ViewBuilder
    private func filamentSections(_ filament: Filament) -> some View {
        Section {
            HStack(spacing: 14) {
                FilamentSwatch(filament: filament, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(filament.catalogName).font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(filament.materialSummary).foregroundStyle(.secondary)
                }
            }
        }
        Section("Filament") {
            if let vendor = filament.vendor {
                NavigationLink(value: CatalogItem.vendor(vendor.id)) {
                    LabeledContent("Vendor", value: vendor.name)
                }
            } else {
                LabeledContent("Vendor", value: "None")
            }
            CatalogDetailRow("Name", filament.name)
            CatalogDetailRow("Material", filament.material)
            LabeledContent("Density", value: SpoolmanFormat.density(filament.density))
            LabeledContent("Diameter", value: SpoolmanFormat.diameter(filament.diameter))
            CatalogDetailRow("Net weight", filament.weight.map { SpoolmanFormat.weight($0) })
            CatalogDetailRow("Empty spool", filament.spoolWeight.map { SpoolmanFormat.weight($0) })
            CatalogDetailRow("Price", filament.price.map { connection.price($0) })
            CatalogDetailRow("Article number", filament.articleNumber)
        }
        Section("Colour and printing") {
            if !filament.colors.isEmpty {
                LabeledContent("Colour", value: filament.colors.map { "#" + $0 }.joined(separator: ", "))
            } else {
                LabeledContent("Colour", value: "—")
            }
            if let direction = filament.multiColorDirection {
                LabeledContent("Colour direction", value: CatalogFilamentDraft.directionTitle(direction))
            }
            CatalogDetailRow("Nozzle", filament.settingsExtruderTemp.map { SpoolmanFormat.temperature($0) })
            CatalogDetailRow("Bed", filament.settingsBedTemp.map { SpoolmanFormat.temperature($0) })
        }
        Section("Notes") {
            LabeledContent("ID", value: "#\(filament.id)")
            LabeledContent("Registered", value: filament.registered.formatted(date: .abbreviated, time: .shortened))
            if let external = filament.externalID, !external.isEmpty {
                LabeledContent("External ID", value: external)
            }
            if let comment = filament.comment, !comment.isEmpty {
                Text(comment)
            }
        }
    }

    private func vendorSection(_ vendor: Vendor) -> some View {
        Section("Vendor") {
            LabeledContent("Name", value: vendor.name)
            CatalogDetailRow("Empty spool", vendor.emptySpoolWeight.map { SpoolmanFormat.weight($0) })
            LabeledContent("ID", value: "#\(vendor.id)")
            LabeledContent("Registered", value: vendor.registered.formatted(date: .abbreviated, time: .shortened))
            if let external = vendor.externalID, !external.isEmpty {
                LabeledContent("External ID", value: external)
            }
            if let comment = vendor.comment, !comment.isEmpty {
                Text(comment)
            }
        }
    }

    @ViewBuilder
    private var relatedSection: some View {
        if let usage = model.usage {
            switch model.item {
            case .filament:
                Section {
                    ForEach(usage.spools) { spool in
                        if connection.spool(spool.id) != nil {
                            NavigationLink {
                                SpoolDetailView(spoolID: spool.id)
                            } label: {
                                CatalogSpoolRow(spool: spool)
                            }
                        } else {
                            CatalogSpoolRow(spool: spool)
                        }
                    }
                    if usage.count > usage.spools.count {
                        Text("Showing \(usage.spools.count) of \(usage.count) spools.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Spools")
                }
            case .vendor(let id):
                Section("Filaments (\(usage.count))") {
                    ForEach(usage.filaments) { filament in
                        NavigationLink(value: CatalogItem.filament(filament.id)) {
                            CatalogFilamentRow(filament: filament)
                        }
                    }
                    Button("Add Filament for This Vendor", systemImage: "plus") {
                        editor = CatalogEditorTarget(kind: .newFilament(vendorID: id))
                    }
                }
            }
        } else if model.error == nil {
            Section {
                ProgressView("Checking where this is used…")
            }
        }
    }

    private var deleteSection: some View {
        Section {
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            Button(role: .destructive) {
                Task { await model.prepareDelete(client: connection.client) }
            } label: {
                if model.checking || model.deleting {
                    HStack {
                        ProgressView()
                        Text(model.deleting ? "Deleting…" : "Checking…")
                    }
                } else {
                    Label("Delete \(model.item.title)…", systemImage: "trash")
                }
            }
            .disabled(model.checking || model.deleting || model.usage?.blocksDeletion == true)
        } footer: {
            if let usage = model.usage {
                Text(usage.deletionNote)
            }
        }
    }
}

private struct CatalogDetailRow: View {
    let title: String
    let value: String?

    init(_ title: String, _ value: String?) {
        self.title = title
        self.value = value
    }

    var body: some View {
        LabeledContent(title, value: display)
    }

    private var display: String {
        guard let value, !value.isEmpty else { return "—" }
        return value
    }
}

private struct CatalogSpoolRow: View {
    let spool: Spool

    var body: some View {
        HStack {
            Text("Spool #\(spool.id)")
            if spool.archived {
                Text("Archived").font(.caption).foregroundStyle(.orange)
            }
            Spacer()
            if let remaining = spool.remainingWeight {
                Text(SpoolmanFormat.weight(remaining)).foregroundStyle(.secondary)
            }
        }
    }
}

/// Extra fields of a filament or vendor, with a button that opens the extra-fields editor.
private struct CatalogExtraFieldsSection: View {
    let item: CatalogItem
    let values: [String: String]
    let edit: () -> Void
    @Environment(ServerConnection.self) private var connection

    private var fields: [ExtraField] {
        switch item {
        case .filament: return connection.filamentFields
        case .vendor: return connection.vendorFields
        }
    }

    var body: some View {
        let rows = ExtraValue.rows(extra: values, fields: fields)
        if !rows.isEmpty || !fields.isEmpty {
            Section {
                ExtraValuesRows(rows: rows)
                Button(rows.isEmpty ? "Set Extra Fields" : "Edit Extra Fields", action: edit)
            } header: {
                Text("Extra fields")
            }
        }
    }
}
