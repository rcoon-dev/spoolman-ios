// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import Observation
import SpoolmanKit

/// Search the server's external catalog and prefill the new-filament form. Nothing is saved
/// until the user adds the spool.
struct ExternalFilamentSearchView: View {
    @Binding var draft: FilamentDraft
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SearchContent(draft: $draft, close: { dismiss() },
                      model: ExternalFilamentSearchModel(client: connection.client))
    }
}

private struct SearchContent: View {
    @Binding var draft: FilamentDraft
    let close: () -> Void
    @State private var model: ObservedSearch
    @State private var search = ""
    @State private var retry = 0
    @Environment(ServerConnection.self) private var connection

    init(draft: Binding<FilamentDraft>, close: @escaping () -> Void,
         model: ExternalFilamentSearchModel) {
        _draft = draft
        self.close = close
        _model = State(initialValue: ObservedSearch(model))
    }

    private struct SearchKey: Hashable {
        var text: String
        var retry: Int
    }

    private var title: String {
        if let name = connection.info?.externalDBName, !name.isEmpty { return name }
        return "SpoolmanDB"
    }

    var body: some View {
        NavigationStack {
            List {
                if let message = model.availabilityError, model.state == .idle {
                    Section {
                        failure(message) {
                            Task { await model.checkAvailability() }
                        }
                    }
                } else if model.state == .idle {
                    Section {
                        Text("Search by manufacturer, filament name, or material, for example \"Polymaker PLA\".")
                            .foregroundStyle(.secondary)
                    }
                }
                if model.state == .loading {
                    HStack {
                        ProgressView()
                        Text("Searching…").foregroundStyle(.secondary)
                    }
                }
                if model.state == .empty {
                    Section {
                        Text("No filaments match \"\(search)\". Try fewer words or a different spelling.")
                            .foregroundStyle(.secondary)
                    }
                }
                if case .failed(let message) = model.state {
                    Section { failure(message) { retry += 1 } }
                }
                if !model.items.isEmpty {
                    Section {
                        ForEach(model.items) { item in
                            NavigationLink {
                                ExternalFilamentReviewView(item: item, replacing: draft.hasFilamentDetails) { vendor in
                                    draft = item.draft(vendors: connection.vendors, vendor: vendor, replacing: draft)
                                    close()
                                }
                            } label: {
                                row(item)
                            }
                        }
                        if model.hasMore {
                            Button {
                                Task { await model.loadMore() }
                            } label: {
                                HStack {
                                    Text(model.loadMoreError == nil ? "Load more" : "Try loading more again")
                                    if model.isLoadingMore {
                                        Spacer()
                                        ProgressView()
                                    }
                                }
                            }
                            .disabled(model.isLoadingMore)
                        }
                        if let message = model.loadMoreError {
                            Text(message).font(.caption).foregroundStyle(.red)
                        }
                    } header: {
                        if let total = model.totalCount {
                            Text("\(model.items.count) of \(total)")
                        }
                    }
                }
                Section {
                    Text("Choosing a filament fills in the form. Nothing is added to Spoolman until you tap Add.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Manufacturer, name, material")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                }
            }
            .task(id: SearchKey(text: search, retry: retry)) {
                await model.update(search: search, force: retry)
            }
            .task { await model.checkAvailability() }
        }
    }

    private func row(_ item: ExternalFilament) -> some View {
        HStack(spacing: 12) {
            FilamentSwatch(filament: item.preview, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).foregroundStyle(.primary)
                Text([item.manufacturer, item.summary].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if !item.details.isEmpty {
                    Text(item.details).font(.caption2).foregroundStyle(.secondary)
                }
                if item.existingFilament(in: connection.filaments) != nil {
                    Label("Already in Spoolman", systemImage: "checkmark.circle")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func failure(_ message: String, retry action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
            Button("Try again", action: action)
        }
    }
}

/// Shows the chosen catalog entry and settles its vendor before filling in the form.
private struct ExternalFilamentReviewView: View {
    let item: ExternalFilament
    let replacing: Bool
    let use: (VendorChoice) -> Void
    @Environment(ServerConnection.self) private var connection
    @State private var freshVendors: [Vendor]?
    @State private var loadingVendors = true

    private var match: ExternalVendorMatch {
        item.vendorMatch(freshVendors ?? connection.vendors)
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    FilamentSwatch(filament: item.preview, size: 40)
                    VStack(alignment: .leading) {
                        Text(item.name).font(.headline)
                        Text(item.manufacturer).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Filament", value: item.summary)
                LabeledContent("Density", value: ExternalFilament.numberText(item.density) + " g/cm³")
                if let tare = item.spoolWeight {
                    LabeledContent("Empty spool", value: SpoolmanFormat.gramsWithUnit(tare))
                }
                if let temp = item.extruderTemp {
                    LabeledContent("Nozzle", value: SpoolmanFormat.temperature(temp))
                }
                if let temp = item.bedTemp {
                    LabeledContent("Bed", value: SpoolmanFormat.temperature(temp))
                }
                if !item.colors.isEmpty {
                    LabeledContent(item.colors.count > 1 ? "Colours" : "Colour",
                                   value: item.colors.joined(separator: ", "))
                }
                if !item.details.isEmpty {
                    Text(item.details).foregroundStyle(.secondary)
                }
                if item.existingFilament(in: connection.filaments) != nil {
                    Text("This filament is already in Spoolman. To reuse it, cancel and choose it under Existing.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                if loadingVendors {
                    HStack {
                        ProgressView()
                        Text("Checking vendors…").foregroundStyle(.secondary)
                    }
                } else {
                    switch match {
                    case .existing(let vendor):
                        LabeledContent("Existing vendor", value: vendor.name)
                    case .missing(let name):
                        Text("\"\(name)\" isn't one of your vendors. You can create it with this filament or leave the vendor out.")
                    case .none:
                        Text("The catalog gives no manufacturer for this filament.")
                    }
                }
            } header: {
                Text("Vendor")
            }
            Section {
                if !loadingVendors {
                    switch match {
                    case .existing(let vendor):
                        Button("Use this filament") { use(.existing(vendor.id)) }
                    case .missing(let name):
                        Button("Create \(name) and use filament") { use(.new(name)) }
                        Button("Use filament without a vendor") { use(.none) }
                    case .none:
                        Button("Use this filament") { use(.none) }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if replacing {
                        Text("This replaces the filament details currently in the form.")
                    }
                    Text("You can edit everything afterwards. A new vendor is created only when you save the spool.")
                }
            }
        }
        .navigationTitle("Import filament")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadVendors() }
    }

    private func loadVendors() async {
        loadingVendors = true
        defer { loadingVendors = false }
        if let page = try? await connection.client.vendors() {
            freshVendors = page.items
            for vendor in page.items {
                if connection.vendors.first(where: { $0.id == vendor.id }) != vendor {
                    connection.add(vendor)
                }
            }
        } else {
            // Offline or refused: the vendors already loaded are the best match available.
            freshVendors = nil
        }
    }
}

/// Multiple colours carried over from the external catalog.
struct ImportedMultiColorField: View {
    @Binding var draft: FilamentDraft

    var body: some View {
        HStack(spacing: 12) {
            FilamentSwatch(filament: Filament(
                id: 0, density: 1.24, diameter: 1.75,
                multiColorHexes: draft.imported.multiColorHexes,
                multiColorDirection: draft.imported.multiColorDirection), size: 28)
            TextField("Colours (FF8800,2244AA)", text: $draft.imported.multiColorHexes)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
        }
        Picker("Colour direction", selection: $draft.imported.multiColorDirection) {
            if draft.imported.multiColorDirection != .coaxial
                && draft.imported.multiColorDirection != .longitudinal {
                Text("Choose…").tag(draft.imported.multiColorDirection)
            }
            Text("Side by side (coaxial)").tag(Optional(MultiColorDirection.coaxial))
            Text("Along the length (longitudinal)").tag(Optional(MultiColorDirection.longitudinal))
        }
        Button("Use a single colour") { draft.useSingleColor() }
    }
}

/// Redraws the SwiftUI screen when the shared search model changes.
@Observable
@MainActor
private final class ObservedSearch {
    @ObservationIgnored private let base: ExternalFilamentSearchModel
    private var revision = 0

    init(_ base: ExternalFilamentSearchModel) {
        self.base = base
        base.onChange = { [weak self] in self?.revision += 1 }
    }

    var state: ExternalFilamentSearchModel.State { _ = revision; return base.state }
    var items: [ExternalFilament] { _ = revision; return base.items }
    var totalCount: Int? { _ = revision; return base.totalCount }
    var hasMore: Bool { _ = revision; return base.hasMore }
    var isLoadingMore: Bool { _ = revision; return base.isLoadingMore }
    var loadMoreError: String? { _ = revision; return base.loadMoreError }
    var availabilityError: String? { _ = revision; return base.availabilityError }

    func checkAvailability() async { await base.checkAvailability() }
    func loadMore() async { await base.loadMore() }
    func update(search text: String, force retry: Int) async {
        await base.update(search: text, force: retry)
    }
}
