// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Scan a product barcode (or a filament label) while adding a spool, and choose the filament
/// whose article number matches.
struct ScanFilamentBarcodeView: View {
    /// Called with the chosen filament.
    var onPick: (Filament) -> Void
    /// Called with a barcode no filament has, to use as a new filament's article number.
    var onUseAsArticleNumber: (String) -> Void
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var availability = ScannerAvailability.current()
    @State private var looking = false
    @State private var result: BarcodeResult?
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScannerPane(availability: availability, isScanning: result == nil && !looking,
                            onCode: { handle($0) },
                            onRetry: { availability = ScannerAvailability.current() })
                if availability != .ready {
                    manualEntry
                }
            }
            .overlay(alignment: .bottom) { resultCard }
            .overlay { if looking { ProgressView().controlSize(.large) } }
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task {
            if availability == .cameraUndecided {
                availability = await ScannerAvailability.requestCamera()
            }
        }
    }

    /// Typing the number works when the camera can't scan, and for worn barcodes.
    private var manualEntry: some View {
        HStack {
            TextField("Barcode or article number", text: $typed)
                .keyboardType(.numbersAndPunctuation)
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitTyped() }
            Button("Look Up") { submitTyped() }
                .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding()
    }

    private func submitTyped() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        handle(text, manual: true)
    }

    private func handle(_ payload: String, manual: Bool = false) {
        guard result == nil, !looking else { return }
        looking = true
        var code = LabelCode.parse(payload)
        if manual, case .unknown(let text) = code {
            // A typed article number that isn't a standard barcode length.
            code = .product(ProductBarcode(digits: ProductBarcode.compact(text), checkDigitValid: true))
        }
        Task {
            let outcome = await ScanLookup(client: connection.client).resolveForNewSpool(code)
            looking = false
            apply(outcome, code: code)
        }
    }

    private func apply(_ outcome: NewSpoolScan, code: ScannedCode) {
        switch outcome {
        case .filament(let filament):
            onPick(filament)
            dismiss()
        case .article(let barcode, let matches):
            if matches.count == 1, let only = matches.first {
                onPick(only)
                dismiss()
            } else {
                result = .matches(barcode, matches)
            }
        case .filamentMissing(let id):
            result = .message("Filament #\(id) isn't on \(connection.server.name).")
        case .spoolMissing(let id):
            result = .message("Spool #\(id) isn't on \(connection.server.name).")
        case .otherServer(let target, let label):
            result = .otherServer(target, label, code)
        case .unknown(let text):
            result = .message("That isn't a barcode or a Spoolman label: \(text)")
        case .failed(let error):
            result = .message(error.userMessage)
        }
    }

    @ViewBuilder
    private var resultCard: some View {
        if let current = result {
            VStack(alignment: .leading, spacing: 12) {
                switch current {
                case .matches(let barcode, let matches):
                    if matches.isEmpty {
                        Text("No filament has article number \(barcode.digits)").font(.headline)
                        if !barcode.checkDigitValid {
                            Text("The barcode's check digit doesn't match, so it may have been misread.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Use as Article Number for a New Filament") {
                            onUseAsArticleNumber(barcode.digits)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Text("\(matches.count) filaments have article number \(barcode.digits)").font(.headline)
                        ForEach(matches) { filament in
                            Button {
                                onPick(filament)
                                dismiss()
                            } label: {
                                HStack {
                                    FilamentSwatch(filament: filament, size: 24)
                                    Text(filament.displayName)
                                    Spacer()
                                }
                            }
                        }
                    }
                case .message(let text):
                    Text(text)
                case .otherServer(let target, let label, let code):
                    Text("Label from another address").font(.headline)
                    Text("This label points at \(label.display), but you're connected to \(connection.server.address.description). \(target.noun.capitalized) #\(target.id) here may be a different \(target.noun).")
                        .foregroundStyle(.secondary)
                    Button("Look Up Here") {
                        looking = true
                        Task {
                            let outcome = await ScanLookup(client: connection.client)
                                .resolveForNewSpool(code, allowOtherServer: true)
                            looking = false
                            result = nil
                            apply(outcome, code: code)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Scan Again") { result = nil }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding()
        }
    }
}

enum BarcodeResult: Equatable {
    case matches(ProductBarcode, [Filament])
    case message(String)
    case otherServer(ScanTarget, LabelLocation, ScannedCode)
}
