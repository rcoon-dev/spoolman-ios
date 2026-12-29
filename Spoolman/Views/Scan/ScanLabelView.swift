// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// What the scan sheet shows after the spool detail.
enum ScanRoute: Hashable {
    case spool(Int)
    case filament(Int)
}

enum ScanAction: Hashable {
    case use, reweigh
}

/// Scan a Spoolman label to open its spool or filament, and offer Use or Reweigh right away.
struct ScanLabelView: View {
    @Environment(ServerConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var availability = ScannerAvailability.current()
    @State private var looking = false
    @State private var result: ScanResult?
    @State private var path: [ScanRoute] = []
    @State private var action: ScanAction?
    @State private var actionSpool: Spool?

    var body: some View {
        NavigationStack(path: $path) {
            ScannerPane(availability: availability, isScanning: result == nil && !looking,
                        onCode: { payload in handle(payload) },
                        onRetry: { availability = ScannerAvailability.current() })
                .overlay(alignment: .bottom) { resultCard }
                .overlay { if looking { ProgressView().controlSize(.large) } }
                .navigationTitle("Scan Label")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
                .onChange(of: path) { _, newPath in
                    // Back at the camera after opening a spool or filament: scan again.
                    if newPath.isEmpty { result = nil }
                }
                .navigationDestination(for: ScanRoute.self) { route in
                    switch route {
                    case .spool(let id):
                        SpoolDetailView(spoolID: id)
                    case .filament(let id):
                        CatalogDetailView(item: .filament(id))
                    }
                }
        }
        .task {
            if availability == .cameraUndecided {
                availability = await ScannerAvailability.requestCamera()
            }
        }
        .sheet(item: $action) { which in
            if let spool = actionSpool {
                NavigationStack {
                    switch which {
                    case .use: UseSpoolView(spool: spool)
                    case .reweigh: ReweighView(spool: spool)
                    }
                }
            }
        }
    }

    private func handle(_ payload: String) {
        guard result == nil, !looking else { return }
        looking = true
        let code = LabelCode.parse(payload)
        Task {
            let outcome = await ScanLookup(client: connection.client).resolve(code)
            looking = false
            apply(outcome, code: code)
        }
    }

    private func apply(_ outcome: ScanOutcome, code: ScannedCode) {
        switch outcome {
        case .spool(let spool):
            connection.upsert(spool)
            result = .spool(spool)
        case .filament(let filament):
            connection.add(filament)
            path.append(.filament(filament.id))
            result = .opened
        case .spoolMissing(let id):
            result = .message("Spool #\(id) isn't on \(connection.server.name).",
                              "It may have been deleted, or the label may be from another server.")
        case .filamentMissing(let id):
            result = .message("Filament #\(id) isn't on \(connection.server.name).",
                              "It may have been deleted, or the label may be from another server.")
        case .otherServer(let target, let label):
            result = .otherServer(target, label, code)
        case .articleMatches(let barcode, let matches):
            result = .barcode(barcode, matches)
        case .unknown(let text):
            result = .message("Not a Spoolman label", "Scanned: \(text.isEmpty ? "(empty)" : text)")
        case .failed(let error):
            result = .message("Couldn't look that up", error.userMessage)
        }
    }

    @ViewBuilder
    private var resultCard: some View {
        if let current = result, current != .opened {
            VStack(alignment: .leading, spacing: 12) {
                switch current {
                case .spool(let spool):
                    spoolResult(spool)
                case .message(let title, let detail):
                    Text(title).font(.headline)
                    Text(detail).foregroundStyle(.secondary)
                    scanAgainButton
                case .otherServer(let target, let label, let code):
                    Text("Label from another address").font(.headline)
                    Text("This label points at \(label.display), but you're connected to \(connection.server.address.description). \(target.noun.capitalized) #\(target.id) here may be a different \(target.noun).")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Look Up Here") { lookUpHere(code) }
                            .buttonStyle(.borderedProminent)
                        scanAgainButton
                    }
                case .barcode(let barcode, let matches):
                    Text("Product barcode \(barcode.digits)").font(.headline)
                    if matches.isEmpty {
                        Text("No filament on \(connection.server.name) has this article number. Scan it while adding a spool to match it.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Matches \(matches.map(\.displayName).joined(separator: ", ")). Scan it while adding a spool to choose that filament.")
                            .foregroundStyle(.secondary)
                    }
                    scanAgainButton
                case .opened:
                    EmptyView()
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding()
        }
    }

    private func spoolResult(_ spool: Spool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                FilamentSwatch(filament: spool.filament, size: 32)
                VStack(alignment: .leading) {
                    Text("Spool #\(spool.id)").font(.headline)
                    Text(spool.filament.displayName).foregroundStyle(.secondary)
                }
            }
            if spool.archived {
                Text("This spool is archived. Restore it before using or reweighing it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button("Use") { openSpool(spool, action: .use) }
                    .buttonStyle(.borderedProminent)
                    .disabled(spool.archived)
                Button("Reweigh") { openSpool(spool, action: .reweigh) }
                    .buttonStyle(.bordered)
                    .disabled(spool.archived)
                Button("Open") { openSpool(spool, action: nil) }
                    .buttonStyle(.bordered)
            }
            scanAgainButton
        }
    }

    private var scanAgainButton: some View {
        Button("Scan Again") { result = nil }
    }

    /// Shows the spool detail in this sheet, then Use or Reweigh on top of it.
    private func openSpool(_ spool: Spool, action which: ScanAction?) {
        result = .opened
        path.append(.spool(spool.id))
        if let which {
            actionSpool = spool
            // Present after the push so the sheet sits over the detail.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                action = which
            }
        }
    }

    private func lookUpHere(_ code: ScannedCode) {
        looking = true
        Task {
            let outcome = await ScanLookup(client: connection.client).resolve(code, allowOtherServer: true)
            looking = false
            apply(outcome, code: code)
        }
    }
}

enum ScanResult: Equatable {
    case spool(Spool)
    case opened
    case message(String, String)
    case otherServer(ScanTarget, LabelLocation, ScannedCode)
    case barcode(ProductBarcode, [Filament])
}

extension ScanAction: Identifiable {
    var id: String { self == .use ? "use" : "reweigh" }
}
