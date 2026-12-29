// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(VisionKit) && canImport(UIKit)
import VisionKit
import Vision
import AVFoundation
#endif

/// Whether this device can scan codes with the camera right now.
enum ScannerAvailability: Equatable {
    case ready
    /// The simulator, or a device without the camera hardware VisionKit needs.
    case unsupported
    /// Camera access was denied or is restricted (for example by Screen Time).
    case cameraDenied
    /// Camera access hasn't been asked for yet.
    case cameraUndecided

    @MainActor
    static func current() -> ScannerAvailability {
        #if canImport(VisionKit) && canImport(UIKit) && !targetEnvironment(macCatalyst)
        guard DataScannerViewController.isSupported else { return .unsupported }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return DataScannerViewController.isAvailable ? .ready : .unsupported
        case .notDetermined:
            return .cameraUndecided
        case .denied, .restricted:
            return .cameraDenied
        @unknown default:
            return .cameraDenied
        }
        #else
        return .unsupported
        #endif
    }

    /// Asks for camera access, then reports the new availability.
    @MainActor
    static func requestCamera() async -> ScannerAvailability {
        #if canImport(VisionKit) && canImport(UIKit) && !targetEnvironment(macCatalyst)
        _ = await AVCaptureDevice.requestAccess(for: .video)
        #endif
        return current()
    }
}

/// A message for devices that can't scan, with a Settings link when camera access is denied.
struct ScannerUnavailableView: View {
    let availability: ScannerAvailability
    var onRetry: () -> Void = {}

    var body: some View {
        switch availability {
        case .unsupported:
            ContentUnavailableView(
                "Scanning isn't available",
                systemImage: "qrcode.viewfinder",
                description: Text("Scanning labels needs a camera and a device that supports live text scanning. The simulator can't scan; try it on an iPhone or iPad."))
        case .cameraDenied:
            ContentUnavailableView {
                Label("Camera access is off", systemImage: "camera.fill")
            } description: {
                Text("Allow camera access for Spoolman in Settings to scan labels and barcodes.")
            } actions: {
                #if canImport(UIKit)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                }
                #endif
            }
        case .cameraUndecided:
            ContentUnavailableView {
                Label("Camera access", systemImage: "camera")
            } description: {
                Text("Spoolman uses the camera only to scan spool labels and filament barcodes.")
            } actions: {
                Button("Allow Camera") {
                    Task {
                        _ = await ScannerAvailability.requestCamera()
                        onRetry()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        case .ready:
            EmptyView()
        }
    }
}

#if canImport(VisionKit) && canImport(UIKit) && !targetEnvironment(macCatalyst)
/// VisionKit's live scanner, reporting each recognised code's payload once.
struct CodeScannerView: UIViewControllerRepresentable {
    /// QR codes for Spoolman labels, and the barcode types printed on filament boxes.
    static let symbologies: [VNBarcodeSymbology] = [
        .qr, .dataMatrix, .aztec, .ean13, .ean8, .upce, .code128, .code39, .itf14,
    ]

    var isScanning: Bool
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: Self.symbologies)],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if isScanning {
            if !scanner.isScanning { try? scanner.startScanning() }
        } else if scanner.isScanning {
            scanner.stopScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        private var lastPayload: String?
        private var lastTime = Date.distantPast

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems { report(item) }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            report(item)
        }

        private func report(_ item: RecognizedItem) {
            guard case .barcode(let barcode) = item, let payload = barcode.payloadStringValue else { return }
            // Ignore the same code seen again within a moment.
            if payload == lastPayload, Date().timeIntervalSince(lastTime) < 2 { return }
            lastPayload = payload
            lastTime = Date()
            onCode(payload)
        }
    }
}
#endif

/// The camera preview when scanning works, otherwise the explanation.
struct ScannerPane: View {
    let availability: ScannerAvailability
    var isScanning: Bool
    var onCode: (String) -> Void
    var onRetry: () -> Void

    var body: some View {
        #if canImport(VisionKit) && canImport(UIKit) && !targetEnvironment(macCatalyst)
        if availability == .ready {
            CodeScannerView(isScanning: isScanning, onCode: onCode)
                .ignoresSafeArea(edges: .bottom)
        } else {
            ScannerUnavailableView(availability: availability, onRetry: onRetry)
        }
        #else
        ScannerUnavailableView(availability: .unsupported)
        #endif
    }
}
