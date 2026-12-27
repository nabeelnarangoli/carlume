import SwiftUI
import VisionKit

/// Two ways to fill in a VIN without typing it: ask the car (read-only, mode 09 PID 02),
/// or scan the label with the camera.
struct VINCaptureRows: View {
    @Binding var vin: String
    @EnvironmentObject var engine: MonitorEngine
    @State private var reading = false
    @State private var scanning = false
    @State private var note: String?

    var body: some View {
        Button {
            reading = true
            note = nil
            engine.readVIN { found in
                reading = false
                if let found {
                    vin = found
                    note = "Read from the car: \(found)."
                } else {
                    note = "The car didn't share its VIN. Some cars don't, especially older ones. Try scanning it instead."
                }
            }
        } label: {
            Label(reading ? "Reading the VIN from the car…" : "Read the VIN from the car",
                  systemImage: "antenna.radiowaves.left.and.right")
        }
        .disabled(reading || !engine.connected || engine.remote != nil)
        .sheet(isPresented: $scanning) { scanner }
        if !engine.connected {
            Text("To read it from the car, connect the reader with the ignition on.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if VINScannerView.isAvailable {
            Button { scanning = true } label: {
                Label("Scan the VIN with the camera", systemImage: "camera.viewfinder")
            }
        }
        if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
    }

    private var scanner: some View {
        NavigationStack {
            VINScannerView { found in
                vin = found
                note = "Scanned: \(found). Check it against the label."
                scanning = false
            }
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                Text("Point the camera at the VIN: bottom corner of the windscreen, the driver's door frame, or the registration card.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding()
            }
            .navigationTitle("Scan the VIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } } }
        }
    }
}

/// Finds a VIN in text or a barcode, allowing for the camera mixing up O/0, I/1 and Q/0
/// (a VIN never uses I, O or Q).
enum VINText {
    static func find(in raw: String) -> String? {
        var candidates: [String] = []
        for line in raw.uppercased().components(separatedBy: .newlines) {
            let fixed = String(line.map { c -> Character in
                switch c {
                case "O", "Q": return "0"
                case "I": return "1"
                default: return c
                }
            })
            let compact = fixed.filter { $0.isLetter || $0.isNumber }
            // US VIN barcodes often start with an extra "I" (read as 1 above).
            if compact.count == 18, line.uppercased().filter({ $0.isLetter || $0.isNumber }).hasPrefix("I") {
                candidates.append(String(compact.dropFirst()))
            }
            if compact.count == 17 { candidates.append(compact) }
            // A VIN inside a longer line, as its own word.
            for word in fixed.split(whereSeparator: { !($0.isLetter || $0.isNumber) }) where word.count == 17 {
                candidates.append(String(word))
            }
        }
        let valid = candidates.filter { VINDecoder.offline($0).valid }
        return valid.first { VINDecoder.offline($0).checkDigitOK } ?? valid.first
    }
}

/// The camera, reading text and barcodes until it sees a VIN.
struct VINScannerView: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.text(), .barcode(symbologies: [.code39, .code128, .dataMatrix, .qr, .pdf417])],
            qualityLevel: .accurate,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        DispatchQueue.main.async { try? vc.startScanning() }
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false
        private var lastSeen: String?

        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            check(allItems)
        }

        func dataScanner(_ scanner: DataScannerViewController, didUpdate updated: [RecognizedItem], allItems: [RecognizedItem]) {
            check(allItems)
        }

        private func check(_ items: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                let text: String?
                var fromBarcode = false
                switch item {
                case .text(let t): text = t.transcript
                case .barcode(let b): text = b.payloadStringValue; fromBarcode = true
                @unknown default: text = nil
                }
                guard let text, let vin = VINText.find(in: text) else { continue }
                // A barcode is exact; printed text must read the same twice in a row.
                if fromBarcode || lastSeen == vin {
                    done = true
                    onFound(vin)
                    return
                }
                lastSeen = vin
            }
        }
    }
}
