// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Add a spool of an existing filament, or of a new filament (and vendor) created on the way.
struct CreateSpoolView: View {
    var onCreated: (Spool) -> Void = { _ in }
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var draft = SpoolDraft()
    @State private var mode: FilamentMode = .existing
    @State private var chosenFilamentID: Int?
    @State private var newFilament = FilamentDraft()
    @State private var saving = false
    @State private var saveError: String?
    /// Whether the extra field definitions have been put into the drafts (once).
    @State private var extrasLoaded = false
    @State private var scanningBarcode = false
    /// What the last barcode scan did, shown under the filament choice.
    @State private var scanNote: String?

    enum FilamentMode: String, CaseIterable, Identifiable {
        case existing, new
        var id: String { rawValue }
        var title: String { self == .existing ? "Existing" : "New filament" }
    }

    private var chosenFilament: Filament? {
        chosenFilamentID.flatMap { id in connection.filaments.first { $0.id == id } }
    }

    /// The draft with the filament choice filled in from the form state.
    private var current: SpoolDraft {
        var value = draft
        value.priceContext = connection.priceContext
        switch mode {
        case .existing: value.filament = chosenFilamentID.map(FilamentChoice.existing)
        case .new:
            var filament = newFilament
            filament.priceContext = connection.priceContext
            value.filament = .new(filament)
        }
        return value
    }

    private var problems: [String] {
        current.problems(filamentWeight: chosenFilament?.weight)
    }

    var body: some View {
        Form {
            Section {
                Picker("Filament", selection: $mode) {
                    ForEach(FilamentMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onAppear { if connection.filaments.isEmpty { mode = .new } }
                Button("Scan Barcode or Label", systemImage: "barcode.viewfinder") {
                    scanningBarcode = true
                }
                if mode == .existing {
                    NavigationLink {
                        FilamentPickerView(selection: $chosenFilamentID)
                    } label: {
                        if let filament = chosenFilament {
                            HStack {
                                FilamentSwatch(filament: filament, size: 24)
                                VStack(alignment: .leading) {
                                    Text(filament.displayName)
                                    Text(filament.materialSummary).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Text("Choose a filament").foregroundStyle(.tint)
                        }
                    }
                }
            } header: {
                Text("Filament")
            } footer: {
                if let scanNote {
                    Text(scanNote)
                } else if mode == .existing && connection.filaments.isEmpty {
                    Text("No filaments on this server yet. Add a new one.")
                }
            }
            .sheet(isPresented: $scanningBarcode) {
                ScanFilamentBarcodeView(
                    onPick: { filament in
                        connection.add(filament)
                        mode = .existing
                        chosenFilamentID = filament.id
                        scanNote = "Chose \(filament.displayName) from the scan."
                    },
                    onUseAsArticleNumber: { digits in
                        mode = .new
                        newFilament.articleNumber = digits
                        scanNote = "No filament has article number \(digits). It's filled in for the new filament."
                    })
            }
            if mode == .new {
                FilamentFields(draft: $newFilament)
            }
            amountSection
            spoolSection
            if !draft.extra.fields.isEmpty {
                Section {
                    ExtraFieldsEditor(draft: $draft.extra)
                } header: {
                    Text("Spool extra fields")
                }
            }
            if let saveError {
                Section {
                    Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Add Spool")
        .task { loadExtraFields() }
        .onChange(of: connection.spoolFields) { _, _ in loadExtraFields() }
        .onChange(of: connection.filamentFields) { _, _ in loadExtraFields() }
        .onChange(of: connection.vendorFields) { _, _ in loadExtraFields() }
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button("Add") { Task { await save() } }
                        .disabled(!problems.isEmpty)
                }
            }
        }
    }

    private var amountSection: some View {
        Section {
            Picker("Starting amount", selection: $draft.startingAmount) {
                ForEach(StartingAmount.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if draft.startingAmount != .full {
                GramsField(draft.startingAmount == .remaining ? "Filament left" : "Already used",
                           text: $draft.amount)
            }
        } header: {
            Text("How full is it?")
        } footer: {
            switch draft.startingAmount {
            case .full: Text("A new, unopened spool.")
            case .remaining: Text("Net filament, without the spool. To use a scale reading, add it full and reweigh it.")
            case .used: Text("Filament already used from it.")
            }
        }
    }

    private var spoolSection: some View {
        Section {
            GramsField("Initial weight", text: $draft.initialWeight, placeholder: initialPlaceholder)
            GramsField("Empty spool weight", text: $draft.spoolWeight, placeholder: tarePlaceholder)
            PriceField("Price", text: $draft.price)
            SuggestingField("Location", text: $draft.location, suggestions: connection.locations)
            SuggestingField("Lot number", text: $draft.lotNumber, suggestions: connection.lotNumbers)
            TextField("Comment", text: $draft.comment, axis: .vertical)
        } header: {
            Text("Spool")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Blank weights use the filament's (then the vendor's for the empty spool).")
                ForEach(problems, id: \.self) { Text($0).foregroundStyle(.orange) }
            }
        }
    }

    private var initialPlaceholder: String {
        switch mode {
        case .existing: return chosenFilament?.weight.map(SpoolmanFormat.grams) ?? "Not set"
        case .new: return newFilament.weight.isEmpty ? "Not set" : newFilament.weight
        }
    }

    private var tarePlaceholder: String {
        switch mode {
        case .existing:
            let value = chosenFilament?.spoolWeight ?? chosenFilament?.vendor?.emptySpoolWeight
            return value.map(SpoolmanFormat.grams) ?? "Not set"
        case .new:
            return newFilament.spoolWeight.isEmpty ? "Not set" : newFilament.spoolWeight
        }
    }

    /// Starts each extra field at its default, once the definitions are known.
    private func loadExtraFields() {
        guard !extrasLoaded,
              !(connection.spoolFields.isEmpty && connection.filamentFields.isEmpty
                && connection.vendorFields.isEmpty) else { return }
        extrasLoaded = true
        draft.extra = ExtraFieldsDraft(fields: connection.spoolFields, mode: .create)
        newFilament.extra = ExtraFieldsDraft(fields: connection.filamentFields, mode: .create)
        newFilament.vendorExtra = ExtraFieldsDraft(fields: connection.vendorFields, mode: .create)
    }

    private func save() async {
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            let result = try await SpoolCreation.run(current, existingFilament: chosenFilament,
                                                     client: connection.client)
            if let vendor = result.vendor { connection.add(vendor) }
            if let filament = result.filament { connection.add(filament) }
            connection.upsert(result.spool)
            connection.announce("Added spool #\(result.spool.id).")
            onCreated(result.spool)
            dismiss()
        } catch let partial as PartialCreation {
            // Don't create the filament twice on retry.
            connection.add(partial.filament)
            chosenFilamentID = partial.filament.id
            mode = .existing
            saveError = partial.localizedDescription
        } catch {
            saveError = (error as? SpoolmanError)?.userMessage
                ?? SpoolmanError.from(transport: error).userMessage
        }
    }
}

/// Searchable list of the server's filaments.
struct FilamentPickerView: View {
    @Binding var selection: Int?
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let words = search.split(separator: " ").map(String.init)
        let visible = connection.filaments
            .filter { filament in
                let text = [filament.displayName, filament.material ?? "", filament.articleNumber ?? ""]
                    .joined(separator: " ")
                return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
            }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        List(visible) { filament in
            Button {
                selection = filament.id
                dismiss()
            } label: {
                HStack {
                    FilamentSwatch(filament: filament, size: 28)
                    VStack(alignment: .leading) {
                        Text(filament.displayName).foregroundStyle(.primary)
                        Text(subtitle(filament)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if filament.id == selection {
                        Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
                    }
                }
            }
        }
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: "Name, vendor, material")
        .navigationTitle("Filament")
    }

    private func subtitle(_ filament: Filament) -> String {
        var parts = [filament.materialSummary]
        if let weight = filament.weight { parts.append(SpoolmanFormat.weight(weight)) }
        return parts.joined(separator: " · ")
    }
}

/// The new-filament fields: vendor, name, material, colour, sizes, temperatures.
struct FilamentFields: View {
    @Binding var draft: FilamentDraft
    @Environment(ServerConnection.self) private var connection
    @State private var newVendorName = ""
    @State private var showingImport = false

    var body: some View {
        Section("New filament") {
            Button {
                showingImport = true
            } label: {
                Label("Import from external catalog", systemImage: "square.and.arrow.down")
            }
            .sheet(isPresented: $showingImport) {
                ExternalFilamentSearchView(draft: $draft).environment(connection)
            }
            Picker("Vendor", selection: vendorTag) {
                Text("None").tag(-1)
                ForEach(connection.vendors) { Text($0.name).tag($0.id) }
                Text("New vendor…").tag(-2)
            }
            if case .new = draft.vendor {
                TextField("Vendor name", text: Binding(
                    get: { if case .new(let name) = draft.vendor { return name }; return "" },
                    set: { draft.vendor = .new($0) }))
                    .textInputAutocapitalization(.words)
            }
            TextField("Name (colour or product line)", text: $draft.name)
                .textInputAutocapitalization(.words)
            // Only typing or picking a material applies defaults; an import keeps the catalog's values.
            SuggestingField("Material", text: Binding(get: { draft.material },
                                                      set: { draft.setMaterial($0) }),
                            suggestions: Array(Set(connection.materials + MaterialDefaults.common)).sorted())
            if draft.hasMultipleColors {
                ImportedMultiColorField(draft: $draft)
            } else {
                HexColorField(hex: $draft.colorHex)
            }
        }
        Section {
            DecimalField("Diameter", text: $draft.diameter, suffix: "mm")
            DecimalField("Density", text: $draft.density, suffix: "g/cm³",
                         placeholder: MaterialDefaults.values(for: draft.material)
                            .map { FormNumber.field($0.density) } ?? "1.24")
            GramsField("Net weight", text: $draft.weight)
            GramsField("Empty spool weight", text: $draft.spoolWeight)
            DecimalField("Nozzle", text: $draft.extruderTemp, suffix: "°C")
            DecimalField("Bed", text: $draft.bedTemp, suffix: "°C")
            PriceField("Filament price", text: $draft.price)
            TextField("Article number", text: $draft.articleNumber)
        } footer: {
            Text("Density turns weight into length. The material fills in a typical value; the box label wins.")
        }
        if !draft.extra.fields.isEmpty {
            Section("Filament extra fields") {
                ExtraFieldsEditor(draft: $draft.extra)
            }
        }
        if case .new = draft.vendor, !draft.vendorExtra.fields.isEmpty {
            Section("Vendor extra fields") {
                ExtraFieldsEditor(draft: $draft.vendorExtra)
            }
        }
    }

    /// -1 none, -2 new, otherwise a vendor id.
    private var vendorTag: Binding<Int> {
        Binding(
            get: {
                switch draft.vendor {
                case .none: return -1
                case .new: return -2
                case .existing(let id): return id
                }
            },
            set: { tag in
                switch tag {
                case -1: draft.vendor = .none
                case -2: if case .new = draft.vendor {} else { draft.vendor = .new("") }
                default: draft.vendor = .existing(tag)
                }
            })
    }
}
