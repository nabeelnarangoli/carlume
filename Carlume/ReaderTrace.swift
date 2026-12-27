import Foundation
import SwiftUI

/// The last few hundred lines of Carlume's conversation with the reader: what was sent, what
/// came back, and which Bluetooth channels were used. For finding out why a car or reader
/// gives no data. Kept in memory only.
final class ReaderTrace: ObservableObject {
    static let shared = ReaderTrace()
    @Published private(set) var lines: [String] = []
    private let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    func add(_ kind: String, _ text: String) {
        let line = "\(time.string(from: Date())) \(kind) \(text)"
        let append = { [self] in
            lines.append(line)
            if lines.count > 500 { lines.removeFirst(lines.count - 500) }
        }
        if Thread.isMainThread { append() } else { DispatchQueue.main.async(execute: append) }
    }

    func clear() { lines = [] }

    var text: String {
        let header = "Carlume reader log, \(Date().formatted(date: .abbreviated, time: .standard))\n"
        return header + lines.joined(separator: "\n")
    }
}

struct ReaderTraceView: View {
    @ObservedObject private var trace = ReaderTrace.shared
    @State private var copied = false

    var body: some View {
        List {
            Section {
                ShareLink(item: trace.text) { Label("Share the log", systemImage: "square.and.arrow.up") }
                Button {
                    UIPasteboard.general.string = trace.text
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy the log", systemImage: "doc.on.doc")
                }
                Button("Clear", role: .destructive) { trace.clear() }
            } footer: {
                Text("→ is what Carlume sent, ← what the reader answered, ✕ a request with no answer. Connect with the ignition on, wait a minute, then share this log.")
            }
            Section {
                if trace.lines.isEmpty {
                    Text("Nothing yet. Connect to the reader first.").foregroundStyle(.secondary)
                }
                ForEach(Array(trace.lines.enumerated().reversed()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced()).textSelection(.enabled)
                }
            } header: {
                Text("Newest first")
            }
        }
        .navigationTitle("Reader log")
        .navigationBarTitleDisplayMode(.inline)
    }
}
