// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

struct CatalogFilamentEditView: View {
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CatalogFilamentDraft
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingDiscard = false
    private let initial: CatalogFilamentDraft
    let onSaved: (CatalogItem) -> Void

    init(draft: CatalogFilamentDraft, onSaved: @escaping (CatalogItem) -> Void) {
        _draft = State(initialValue: draft)
        initial = draft
        self.onSaved = onSaved
    }

    private var dirty: Bool { draft != initial }

    var body: some View {
        Form {
            identitySection
            propertiesSection
            colorSection
            Section("Printing temperatures") {
                DecimalField("Nozzle", text: $draft.extruderTemp, suffix: "°C")
                DecimalField("Bed", text: $draft.bedTemp, suffix: "°C")
            }
            Section("Notes") {
                TextField("Article number", text: $draft.articleNumber)
                TextField("Comment", text: $draft.comment, axis: .vertical)
                    .lineLimit(2...6)
            }
            CatalogFormProblems(problems: visibleProblems, error: saveError)
        }
        .disabled(saving)
        .navigationTitle(draft.isEditing ? "Edit Filament" : "Add Filament")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving || dirty)
        .onChange(of: draft.material) { previous, _ in
            draft.applyMaterialDefaults(previous: previous)
        }
        .toolbar {
            CatalogEditToolbar(
                isEditing: draft.isEditing, saving: saving,
                canSave: draft.problems.isEmpty && (!draft.isEditing || dirty),
                cancel: { if dirty { confirmingDiscard = true } else { dismiss() } },
                save: { Task { await save() } })
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private var visibleProblems: [String] {
        if !draft.isEditing && !dirty { return [] }
        return draft.problems
    }

    private var vendorChoices: [Vendor] {
        var vendors = connection.vendors
        if let vendor = draft.original?.vendor, !vendors.contains(where: { $0.id == vendor.id }) {
            vendors.append(vendor)
        }
        return vendors.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var materialChoices: [String] {
        var result = connection.materials
        for material in MaterialDefaults.common where !result.contains(material) {
            result.append(material)
        }
        return result
    }

    private var identitySection: some View {
        Section("Filament") {
            TextField("Name", text: $draft.name)
            Picker("Vendor", selection: $draft.vendorID) {
                Text("No vendor").tag(Int?.none)
                ForEach(vendorChoices) { vendor in
                    Text(vendor.name).tag(Optional(vendor.id))
                }
            }
            .disabled(draft.createsVendor)
            if !draft.isEditing {
                Toggle("Create a new vendor", isOn: $draft.createsVendor)
                if draft.createsVendor {
                    TextField("New vendor name", text: $draft.newVendorName)
                }
            }
            SuggestingField("Material", text: $draft.material, suggestions: materialChoices)
                .textInputAutocapitalization(.characters)
        }
    }

    private var propertiesSection: some View {
        Section {
            DecimalField("Density", text: $draft.density, suffix: "g/cm³",
                         placeholder: draft.isEditing ? "" : "From material")
            DecimalField("Diameter", text: $draft.diameter, suffix: "mm")
            GramsField("Net weight", text: $draft.weight, placeholder: "Not set")
            GramsField("Empty spool", text: $draft.spoolWeight, placeholder: "Not set")
            DecimalField("Price", text: $draft.price, suffix: connection.currency, placeholder: "Not set")
        } header: {
            Text("Properties")
        } footer: {
            if draft.isEditing {
                Text("Clear an optional field to remove its value. Extra fields are kept.")
            }
        }
    }

    private var colorSection: some View {
        Section {
            Picker("Colours", selection: $draft.colorMode) {
                ForEach(CatalogColorMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            if draft.colorMode == .single {
                HexColorField(hex: $draft.colorHex)
            } else {
                TextField("FF0000,00FF00", text: $draft.multiColorHexes)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .accessibilityLabel("Colours separated by commas")
                Picker("Direction", selection: $draft.multiColorDirection) {
                    ForEach(draft.directionChoices, id: \.self) { direction in
                        Text(CatalogFilamentDraft.directionTitle(direction)).tag(direction)
                    }
                }
            }
        } header: {
            Text("Colour")
        } footer: {
            if draft.colorMode == .multiple {
                Text("Separate hex colours with commas.")
            }
        }
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        let editing = draft.isEditing
        do {
            let saved = try await CatalogSave.filament(draft, client: connection.client) { vendor in
                draft.useCreatedVendor(vendor)
                connection.catalogSaved(vendor)
            }
            connection.catalogSaved(saved, affectsSpools: editing)
            if editing {
                // Spoolman derives spool weights and lengths from the filament. Keep the local
                // update if this refresh fails; pulling to refresh tries again.
                let connection = self.connection
                Task { try? await connection.reloadSpools() }
            }
            connection.announce(editing ? "Saved filament \(saved.catalogName)." : "Added filament \(saved.catalogName).")
            onSaved(.filament(saved.id))
            dismiss()
        } catch {
            var message = CatalogMessage.error(error)
            if let vendor = draft.createdVendor {
                message = "Vendor \"\(vendor.name)\" was added. Saving again will use that vendor. \(message)"
            }
            saveError = message
        }
    }
}

struct CatalogVendorEditView: View {
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CatalogVendorDraft
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingDiscard = false
    private let initial: CatalogVendorDraft
    let onSaved: (CatalogItem) -> Void

    init(draft: CatalogVendorDraft, onSaved: @escaping (CatalogItem) -> Void) {
        _draft = State(initialValue: draft)
        initial = draft
        self.onSaved = onSaved
    }

    private var dirty: Bool { draft != initial }

    var body: some View {
        Form {
            Section("Vendor") {
                TextField("Name", text: $draft.name)
                GramsField("Empty spool", text: $draft.emptySpoolWeight, placeholder: "Not set")
            }
            Section("Notes") {
                TextField("Comment", text: $draft.comment, axis: .vertical)
                    .lineLimit(2...6)
            }
            CatalogFormProblems(problems: visibleProblems, error: saveError)
        }
        .disabled(saving)
        .navigationTitle(draft.isEditing ? "Edit Vendor" : "Add Vendor")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving || dirty)
        .toolbar {
            CatalogEditToolbar(
                isEditing: draft.isEditing, saving: saving,
                canSave: draft.problems.isEmpty && (!draft.isEditing || dirty),
                cancel: { if dirty { confirmingDiscard = true } else { dismiss() } },
                save: { Task { await save() } })
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private var visibleProblems: [String] {
        if !draft.isEditing && !dirty { return [] }
        return draft.problems
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        let editing = draft.isEditing
        do {
            let saved = try await CatalogSave.vendor(draft, client: connection.client)
            connection.catalogSaved(saved, affectsFilaments: editing)
            connection.announce(editing ? "Saved vendor \(saved.name)." : "Added vendor \(saved.name).")
            onSaved(.vendor(saved.id))
            dismiss()
        } catch {
            saveError = CatalogMessage.error(error)
        }
    }
}

private struct CatalogFormProblems: View {
    let problems: [String]
    let error: String?

    var body: some View {
        if !problems.isEmpty || error != nil {
            Section {
                ForEach(problems, id: \.self) { problem in
                    Text(problem).foregroundStyle(.orange)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
        }
    }
}

private struct CatalogEditToolbar: ToolbarContent {
    let isEditing: Bool
    let saving: Bool
    let canSave: Bool
    let cancel: () -> Void
    let save: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", action: cancel).disabled(saving)
        }
        ToolbarItem(placement: .confirmationAction) {
            if saving {
                ProgressView()
            } else {
                Button(isEditing ? "Save" : "Add", action: save).disabled(!canSave)
            }
        }
    }
}
