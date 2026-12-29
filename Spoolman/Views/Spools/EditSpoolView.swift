// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Edit a spool's filament, weights, price, location, lot, and comment. Sends only the fields
/// that changed, so extra fields and anything this app does not know about stay as they are.
struct EditSpoolView: View {
    let spool: Spool
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SpoolEditDraft
    @State private var filamentSelection: Int?
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingDiscard = false

    init(spool: Spool) {
        self.spool = spool
        _draft = State(initialValue: SpoolEditDraft(spool))
        _filamentSelection = State(initialValue: spool.filament.id)
    }

    private var filament: Filament {
        connection.filaments.first { $0.id == draft.filamentID } ?? spool.filament
    }

    var body: some View {
        Form {
            Section("Filament") {
                NavigationLink {
                    FilamentPickerView(selection: $filamentSelection)
                } label: {
                    HStack {
                        FilamentSwatch(filament: filament, size: 24)
                        VStack(alignment: .leading) {
                            Text(filament.displayName)
                            Text(filament.materialSummary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                GramsField("Initial weight", text: $draft.initialWeight,
                           placeholder: filament.weight.map(SpoolmanFormat.grams) ?? "Not set")
                GramsField("Empty spool weight", text: $draft.spoolWeight,
                           placeholder: (filament.spoolWeight ?? filament.vendor?.emptySpoolWeight)
                               .map(SpoolmanFormat.grams) ?? "Not set")
                GramsField("Used", text: $draft.usedWeight)
            } header: {
                Text("Weight")
            } footer: {
                Text("Initial is the net filament when full. To record printing, use Use filament or Reweigh instead of editing Used.")
            }
            if !draft.extra.fields.isEmpty {
                Section {
                    ExtraFieldsEditor(draft: $draft.extra)
                } header: {
                    Text("Extra fields")
                } footer: {
                    Text("Leave a field empty to clear it.")
                }
            }
            Section("Spool") {
                PriceField("Price", text: $draft.price)
                SuggestingField("Location", text: $draft.location, suggestions: connection.locations)
                SuggestingField("Lot number", text: $draft.lotNumber, suggestions: connection.lotNumbers)
                TextField("Comment", text: $draft.comment, axis: .vertical)
            }
            if !draft.problems.isEmpty || saveError != nil {
                Section {
                    ForEach(draft.problems, id: \.self) { Text($0).foregroundStyle(.orange) }
                    if let saveError {
                        Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("Edit Spool #\(spool.id)")
        .onChange(of: connection.currency, initial: true) { _, code in
            draft.priceContext.currency = code
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if draft.extra.fields.isEmpty {
                draft.extra.update(fields: connection.spoolFields)
            }
        }
        .onChange(of: connection.spoolFields) { _, fields in
            if draft.extra.fields.isEmpty { draft.extra.update(fields: fields) }
        }
        .onChange(of: filamentSelection) { _, id in if let id { draft.filamentID = id } }
        .interactiveDismissDisabled(saving || draft.hasChanges)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if draft.hasChanges { confirmingDiscard = true } else { dismiss() }
                }
                .disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button("Save") { Task { await save() } }
                        .disabled(!draft.hasChanges || !draft.problems.isEmpty)
                }
            }
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private func save() async {
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            let updated = try await connection.client.updateSpool(spool.id, try draft.patch())
            connection.upsert(updated)
            connection.announce("Saved spool #\(updated.id).")
            dismiss()
        } catch {
            saveError = (error as? DraftError)?.errorDescription
                ?? SpoolmanError.from(transport: error).userMessage
        }
    }
}
