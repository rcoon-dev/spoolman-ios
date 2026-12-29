// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Put the spool on a scale and type the reading: Spoolman works out what was used.
struct ReweighView: View {
    let spool: Spool
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var reading = ""
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingReset = false
    @FocusState private var focused: Bool

    private var grams: Double? { SpoolmanFormat.parseNumber(reading) }

    private var plan: Result<ReweighPlan, DraftError>? {
        grams.map { ReweighPlan.make(spool: spool, grossWeight: $0) }
    }

    var body: some View {
        Form {
            Section {
                SpoolHeader(spool: spool)
            }
            Section {
                HStack {
                    TextField("Scale reading", text: $reading)
                        .keyboardType(.decimalPad)
                        .font(.title2.monospacedDigit())
                        .focused($focused)
                        .accessibilityLabel("Scale reading in grams")
                    Text("g").font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            } header: {
                Text("Weigh the whole spool")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let gross = spool.expectedGrossWeight {
                        Text("The scale should read about \(SpoolmanFormat.gramsWithUnit(gross)) now.")
                    }
                    if spool.effectiveSpoolWeight == nil {
                        Text("No empty spool weight is set, so the reading counts as filament only.")
                            .foregroundStyle(.orange)
                    }
                    if !connection.features.hasMeasure {
                        Text("This Spoolman is older than 0.17, so the change is saved as an edit.")
                    }
                }
            }
            Section {
                switch plan {
                case .success(let plan)?:
                    Label(plan.summary, systemImage: "scalemass")
                case .failure(let error)?:
                    Text(error.localizedDescription).foregroundStyle(.orange)
                case nil:
                    if !reading.isEmpty { Text("That is not a number.").foregroundStyle(.orange) }
                }
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Reweigh")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
        .interactiveDismissDisabled(saving)
        .confirmationDialog("Reset the initial weight?", isPresented: $confirmingReset,
                            titleVisibility: .visible) {
            Button("Reset Initial Weight", role: .destructive) { Task { await save() } }
        } message: {
            if case .success(let plan)? = plan {
                Text("The reading is heavier than a full spool. \(plan.summary)")
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button("Save") {
                        if resetsInitialWeight { confirmingReset = true } else { Task { await save() } }
                    }
                    .disabled(!isValid)
                }
            }
        }
    }

    /// A reading above a full spool rewrites the initial weight, so the user confirms first.
    private var resetsInitialWeight: Bool {
        if case .success(let plan)? = plan, case .resetInitial = plan.outcome { return true }
        return false
    }

    private var isValid: Bool {
        if case .success? = plan { return true }
        return false
    }

    private func save() async {
        guard case .success(let plan)? = plan, let grams else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            let notice = plan.notice(spoolID: spool.id)
            let updated = try await connection.spoolUndo.reweigh(spool, grossWeight: grams,
                                                                 features: connection.features, message: notice,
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
