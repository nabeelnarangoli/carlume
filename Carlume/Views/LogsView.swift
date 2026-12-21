import SwiftUI
import UIKit

// MARK: - Log files on the phone

/// One log file: a day's values (yyyy-MM-dd.csv) or the events file (events.csv).
struct LogFile: Identifiable, Hashable {
    let url: URL
    let size: Int
    let modified: Date

    var id: URL { url }
    var isEvents: Bool { url.lastPathComponent == "events.csv" }
    var isFault: Bool { url.lastPathComponent.hasPrefix("fault-") }

    var day: Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: url.deletingPathExtension().lastPathComponent)
    }

    var title: String {
        if isEvents { return "Events" }
        if isFault {
            // fault-2026-12-20-231405-stored-P0128.csv
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            return parts.count > 5 ? parts[5...].joined(separator: " ") : "Fault snapshot"
        }
        guard let d = day else { return url.lastPathComponent }
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM yyyy"
        return f.string(from: d)
    }

    var subtitle: String {
        let kind = isEvents ? "Connects, alerts, pauses"
            : (isFault ? modified.formatted(date: .abbreviated, time: .shortened) + " · 90 seconds around the warning"
                       : "Every value, once a second")
        return "\(kind) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
    }

    /// The name the shared copy gets, so it's clear where it came from.
    var shareName: String {
        isEvents ? "Carlume-events.csv" : (isFault ? "Carlume-\(url.lastPathComponent)" : "Carlume-\(url.lastPathComponent)")
    }
}

enum LogStore {
    static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("logs", isDirectory: true)
    }

    /// Daily files newest first, then the events file.
    static func list() -> [LogFile] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        let files = urls.filter { $0.pathExtension.lowercased() == "csv" }.map { url -> LogFile in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return LogFile(url: url, size: v?.fileSize ?? 0, modified: v?.contentModificationDate ?? .distantPast)
        }
        let daily = files.filter { !$0.isEvents && !$0.isFault }.sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
        let faults = files.filter { $0.isFault }.sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
        return daily + faults + files.filter { $0.isEvents }
    }

    /// A copy in the temporary folder, so the share sheet gets a fixed snapshot
    /// while the app keeps writing to today's file.
    static func shareCopy(of file: LogFile) -> URL? {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(file.shareName)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: file.url, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    /// All logs in one zip file. iOS makes the zip itself when a folder is read "for uploading".
    static func zipAll() -> URL? {
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.locale = Locale(identifier: "en_US_POSIX")
            return f.string(from: Date())
        }()
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("Carlume-logs-\(stamp).zip")
        var result: URL?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: [.forUploading], error: &error) { zipURL in
            try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.copyItem(at: zipURL, to: dest)) != nil {
                result = dest
            }
        }
        return result
    }

    /// The header line and the last lines of a file, reading only its end so big files open fast.
    static func tail(of url: URL, maxBytes: Int = 96_000) -> (header: String, lines: [String], cut: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ("", [], false) }
        defer { try? handle.close() }
        let headerData = handle.readData(ofLength: 4_000)
        let header = String(decoding: headerData, as: UTF8.self).components(separatedBy: "\n").first ?? ""
        let size = Int(handle.seekToEndOfFile())
        let start = max(0, size - maxBytes)
        handle.seek(toFileOffset: UInt64(start))
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        var lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
        if start > 0, !lines.isEmpty { lines.removeFirst() }      // first line is likely cut in half
        if start == 0, !lines.isEmpty { lines.removeFirst() }     // that's the header itself
        return (header, lines, start > 0)
    }

    /// Splits one CSV line, keeping commas inside quotes.
    static func fields(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quoted = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { cur.append("\""); i += 1 } else { quoted = false }
                } else {
                    cur.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == "," {
                out.append(cur); cur = ""
            } else {
                cur.append(c)
            }
            i += 1
        }
        out.append(cur)
        return out
    }
}

// MARK: - Share sheet

struct SharePayload: Identifiable {
    let id = UUID()
    let items: [URL]
}

/// The iPhone share sheet: Save to Files, AirDrop, WhatsApp, Mail and so on.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Logs list

struct LogsView: View {
    @State private var files: [LogFile] = []
    @State private var share: SharePayload?
    @State private var zipping = false
    @State private var failed = false

    var body: some View {
        List {
            if files.isEmpty {
                Section {
                    Text("No logs yet. The app starts saving once it's connected to a reader. Demo mode isn't saved.")
                        .foregroundStyle(.secondary)
                }
            } else {
                let daily = files.filter { !$0.isEvents && !$0.isFault }
                if !daily.isEmpty {
                    Section(header: Text("Daily values"),
                            footer: Text("Swipe left to share one file, or tap to look inside.")) {
                        ForEach(daily) { row($0) }
                    }
                }
                let faults = files.filter { $0.isFault }
                if !faults.isEmpty {
                    Section(header: Text("Fault snapshots"),
                            footer: Text("Saved when a new fault code or warning appears: the 60 seconds before it and the 30 after. Share one with your mechanic.")) {
                        ForEach(faults) { row($0) }
                    }
                }
                let events = files.filter { $0.isEvents }
                if !events.isEmpty {
                    Section(header: Text("Events")) {
                        ForEach(events) { row($0) }
                    }
                }
                Section(footer: Text("Share opens the iPhone share sheet: choose Save to Files to download, or send it by WhatsApp, Mail or AirDrop. The files open in Excel, Numbers or Google Sheets.")) {
                    Button {
                        shareAll()
                    } label: {
                        HStack {
                            Label("Share all logs (zip)", systemImage: "archivebox")
                            Spacer()
                            if zipping { ProgressView() }
                        }
                    }
                    .disabled(zipping)
                }
            }
        }
        .navigationTitle("Logs")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { shareAll() } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(files.isEmpty || zipping)
                    .accessibilityLabel("Share all logs")
            }
        }
        .onAppear(perform: reload)
        .refreshable { reload() }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .alert("Couldn't prepare the file", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again in a moment.")
        }
    }

    private func row(_ file: LogFile) -> some View {
        NavigationLink {
            LogFileView(file: file)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(file.title, systemImage: file.isEvents ? "list.bullet.rectangle" : "tablecells")
                Text(file.subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .trailing) {
            Button {
                shareOne(file)
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .tint(.blue)
        }
    }

    private func reload() { files = LogStore.list() }

    private func shareOne(_ file: LogFile) {
        if let url = LogStore.shareCopy(of: file) { share = SharePayload(items: [url]) } else { failed = true }
    }

    private func shareAll() {
        zipping = true
        DispatchQueue.global(qos: .userInitiated).async {
            let url = LogStore.zipAll()
            DispatchQueue.main.async {
                zipping = false
                if let url { share = SharePayload(items: [url]) } else { failed = true }
            }
        }
    }
}

// MARK: - One file

struct LogFileView: View {
    let file: LogFile
    @State private var header = ""
    @State private var lines: [String] = []
    @State private var cut = false
    @State private var share: SharePayload?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                LabeledContent("Last written", value: file.modified.formatted(date: .abbreviated, time: .shortened))
                Button {
                    if let url = LogStore.shareCopy(of: file) { share = SharePayload(items: [url]) } else { failed = true }
                } label: {
                    Label("Download or share", systemImage: "square.and.arrow.up")
                }
            }

            if file.isEvents {
                Section(header: Text(cut ? "Latest events" : "Events"), footer: footer) {
                    ForEach(Array(lines.reversed().enumerated()), id: \.offset) { item in
                        eventRow(item.element)
                    }
                }
            } else {
                Section(header: Text(cut ? "Latest rows" : "Rows"), footer: footer) {
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(header).bold()
                            ForEach(Array(lines.suffix(200).reversed().enumerated()), id: \.offset) { item in
                                Text(item.element)
                            }
                        }
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle(file.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    if let url = LogStore.shareCopy(of: file) { share = SharePayload(items: [url]) } else { failed = true }
                } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Download or share")
            }
        }
        .onAppear {
            let t = LogStore.tail(of: file.url)
            header = t.header
            lines = t.lines
            cut = t.cut
        }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .alert("Couldn't prepare the file", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var footer: Text {
        Text(cut || lines.count > 200
             ? "Newest first. Only the latest part is shown here; the shared file has everything."
             : "Newest first.")
    }

    private func eventRow(_ line: String) -> some View {
        let f = LogStore.fields(line)
        let time = f.first.flatMap { ISO8601DateFormatter().date(from: $0) }
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(f.count > 1 ? f[1] : "").font(.subheadline.bold())
                Spacer()
                if let time {
                    Text(time.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if f.count > 2 {
                Text(f[2...].joined(separator: ",")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
