import SwiftUI

@main
struct PaperClipMobile: App {
    @StateObject private var devices = FileDevices()
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ScrollView {
                    FileDevicesView(devices: devices)
                        .padding(20)
                        .frame(maxWidth: 580, alignment: .leading)
                }
                .navigationTitle("Devices")
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }
}

import VisionKit
import AVFoundation

struct PairScanner: UIViewControllerRepresentable {
    static var supported: Bool { DataScannerViewController.isSupported }
    let finish: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced, recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor [weak scanner] in
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard let scanner, scanner.delegate != nil else { return }
            guard granted, DataScannerViewController.isAvailable else { finish(nil); return }
            do { try scanner.startScanning() } catch { finish(nil) }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    final class Coordinator: DataScannerViewControllerDelegate {
        private let finish: (String?) -> Void
        init(finish: @escaping (String?) -> Void) { self.finish = finish }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in items {
                if let code = barcode.payloadStringValue, code.hasPrefix("paperclip://files/") {
                    scanner.stopScanning()
                    finish(code)
                    return
                }
            }
        }
    }
}
