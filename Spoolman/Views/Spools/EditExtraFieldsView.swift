// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Which entity's extra fields a form edits.
enum ExtraTarget: Hashable, Identifiable {
    case filament(Int)
    case vendor(Int)

    var id: Self { self }
}

/// Edit the extra fields of an existing filament or vendor. Sends only the changed fields;
/// an emptied field is cleared.
struct EditExtraFieldsView: View {
    let target: ExtraTarget
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ExtraFieldsDraft?
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingDiscard = false

    private var title: String {
        switch target {
        case .filament(let id):
            let name = connection.filaments.first { $0.id == id }?.displayName
            return name.map { "\($0) Extra Fields" } ?? "Filament Extra Fields"
        case .vendor(let id):
            let name = connection.vendors.first { $0.id == id }?.name
            return name.map { "\($0) Extra Fields" } ?? "Vendor Extra Fields"
        }
    }

    private var storedValues: [String: String]? {
        switch target {
        case .filament(let id): return connection.filaments.first { $0.id == id }?.extra
        case .vendor(let id): return connection.vendors.first { $0.id == id }?.extra
        }
    }

    private var definitions: [ExtraField] {
        switch target {
        case .filament: return connection.filamentFields
        case .vendor: return connection.vendorFields
        }
    }

    var body: some View {
        Form {
            if let current = draft {
                if current.fields.isEmpty {
                    Text("No extra fields are defined for this \(entityName).")
                        .foregroundStyle(.secondary)
                } else {
                    Section {
                        ExtraFieldsEditor(draft: Binding(get: { draft ?? current }, set: { draft = $0 }))
                    } footer: {
                        Text("Leave a field empty to clear it.")
                    }
                }
                let undefined = current.undefinedValues
                if !undefined.isEmpty {
                    Section("Other values") {
                        ForEach(undefined, id: \.key) { item in
                            LabeledContent(item.key, value: ExtraValue.display(item.value))
                        }
                    }
                }
            } else {
                ProgressView()
            }
            if let draft, !draft.problems.isEmpty || saveError != nil {
                Section {
                    ForEach(draft.problems, id: \.self) { Text($0).foregroundStyle(.orange) }
                    if let saveError {
                        Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if draft == nil, let values = storedValues {
                draft = ExtraFieldsDraft(fields: definitions, values: values, mode: .edit)
            }
        }
        .interactiveDismissDisabled(saving || draft?.hasChanges == true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if draft?.hasChanges == true { confirmingDiscard = true } else { dismiss() }
                }
                .disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button("Save") { Task { await save() } }
                        .disabled(draft?.hasChanges != true || !(draft?.problems.isEmpty ?? true))
                }
            }
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private var entityName: String {
        if case .filament = target { return "filament" }
        return "vendor"
    }

    private func save() async {
        guard let draft else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            guard let changes = try draft.changes() else { dismiss(); return }
            switch target {
            case .filament(let id):
                connection.replace(try await connection.client.updateFilament(id, extra: changes))
            case .vendor(let id):
                connection.replace(try await connection.client.updateVendor(id, extra: changes))
            }
            connection.announce("Saved extra fields.")
            dismiss()
        } catch {
            saveError = (error as? DraftError)?.errorDescription
                ?? SpoolmanError.from(transport: error).userMessage
        }
    }
}
