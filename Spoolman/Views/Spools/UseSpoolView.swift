// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Record filament used by weight or length, or put some back, with a preview of what is left.
struct UseSpoolView: View {
    let spool: Spool
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @SceneStorage("useUnit") private var unit: UseUnit = .grams
    @State private var draft = UseDraft()
    @State private var saving = false
    @State private var saveError: String?
    @FocusState private var amountFocused: Bool

    private var current: UseDraft {
        var value = draft
        value.unit = unit
        return value
    }

    var body: some View {
        let preview = current.preview(for: spool)
        Form {
            Section {
                SpoolHeader(spool: spool)
            }
            Section {
                Picker("Measured by", selection: $unit) {
                    Text("Weight (g)").tag(UseUnit.grams)
                    Text("Length (m)").tag(UseUnit.metres)
                    Text("Length (mm)").tag(UseUnit.millimetres)
                }
                .pickerStyle(.segmented)
                HStack {
                    TextField("Amount", text: $draft.amount)
                        .keyboardType(.decimalPad)
                        .font(.title2.monospacedDigit())
                        .focused($amountFocused)
                        .accessibilityLabel("Amount in \(unitName)")
                    Text(unit.symbol).font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(current.presets, id: \.self) { preset in
                            Button(SpoolmanFormat.grams(preset) + " " + unit.symbol) {
                                draft.amount = SpoolmanFormat.grams(preset)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("\(SpoolmanFormat.grams(preset)) \(unitName)")
                        }
                    }
                }
                Toggle("Put back instead", isOn: $draft.putBack)
            } header: {
                Text(draft.putBack ? "Put filament back" : "Use filament")
            } footer: {
                if unit != .grams {
                    Text("Spoolman turns length into weight with the filament's diameter (\(SpoolmanFormat.diameter(spool.filament.diameter))) and density (\(SpoolmanFormat.density(spool.filament.density))).")
                }
            }
            Section {
                if let preview {
                    Label(preview.summary, systemImage: preview.overdraws ? "exclamationmark.triangle" : "arrow.right.circle")
                        .foregroundStyle(preview.overdraws ? .orange : .primary)
                    if unit != .grams {
                        LabeledContent("Weight", value: SpoolmanFormat.gramsWithUnit(abs(preview.grams)))
                    }
                } else if !draft.amount.isEmpty, let problem = current.problem {
                    Text(problem).foregroundStyle(.orange)
                }
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Use Filament")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { amountFocused = true }
        .interactiveDismissDisabled(saving)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button(draft.putBack ? "Put Back" : "Use") { Task { await save() } }
                        .disabled(current.request == nil)
                }
            }
        }
    }

    private var unitName: String {
        switch unit {
        case .grams: return "grams"
        case .metres: return "metres"
        case .millimetres: return "millimetres"
        }
    }

    private func save() async {
        guard let request = current.request, let grams = current.grams(for: spool.filament) else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            let notice = UsePreview.notice(grams: grams, spoolID: spool.id)
            let updated = try await connection.spoolUndo.use(spool, request, message: notice,
                                                             window: connection.undoWindow)
            connection.upsert(updated)
            connection.announce(notice)
            dismiss()
        } catch {
            saveError = (error as? DraftError)?.errorDescription
                ?? SpoolmanError.from(transport: error).userMessage
        }
    }
}
