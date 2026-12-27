import SwiftUI
import VisionKit

/// Fills in a VIN by asking the car over OBD (read-only), connecting first if needed. If the
/// car won't share it, the label can be scanned with the camera instead.
struct VINCaptureRows: View {
    @Binding var vin: String
    @EnvironmentObject var engine: MonitorEngine
    @State private var reading = false
    @State private var scanning = false
    @State private var note: String?
    @State private var failed = false
    @State private var progressText: String?

    var body: some View {
        Button {
            reading = true
            note = nil
            failed = false
            engine.readVIN(progress: { step in progressText = step }) { found, problem in
                reading = false
                progressText = nil
                if let found {
                    vin = found
                    note = "Read from the car: \(found)."
                } else {
                    failed = true
                    note = problem
                }
            }
        } label: {
            Label(reading ? (progressText ?? "Reading the VIN…") : "Read the VIN from the car (OBD)",
                  systemImage: "antenna.radiowaves.left.and.right")
        }
        .disabled(reading || engine.remote != nil)
        .sheet(isPresented: $scanning) { scanner }
        if !reading && note == nil {
            Text("Plug in the reader and switch the ignition on. Carlume connects and asks the car for its VIN (chassis number).")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
        // Only if the car won't share it: read the label instead.
        if failed && VINScannerView.isAvailable {
            Button { scanning = true } label: {
                Label("Scan the VIN label with the camera", systemImage: "camera.viewfinder")
            }
        }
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
