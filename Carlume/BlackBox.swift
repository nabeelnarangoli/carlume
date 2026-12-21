import Foundation

/// A fault "black box": the app keeps the last 60 seconds of readings in memory, and when
/// a new fault code or warning appears it saves those 60 seconds plus the next 30 to a
/// file the mechanic can open (Logs > Fault snapshots, and listed in the PDF report).
final class BlackBox {
    private struct Row { let time: Date; let values: [String: Double] }

    private var buffer: [Row] = []
    private var capture: (reason: String, started: Date, rows: [Row])?
    private var lastSaved = Date.distantPast

    static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Snapshot files, newest first.
    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("fault-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Every round, with the latest numbers.
    func record(_ values: [String: Double]) {
        let row = Row(time: Date(), values: values)
        buffer.append(row)
        buffer.removeAll { row.time.timeIntervalSince($0.time) > 60 }
        if var c = capture {
            c.rows.append(row)
            capture = c
            if row.time.timeIntervalSince(c.started) >= 30 { write(c) ; capture = nil }
        }
    }

    /// A new fault or warning: start a snapshot (at most one every 5 minutes).
    func trigger(_ reason: String) {
        guard capture == nil, Date().timeIntervalSince(lastSaved) > 300 else { return }
        capture = (reason, Date(), buffer)
        lastSaved = Date()
    }

    private func write(_ c: (reason: String, started: Date, rows: [Row])) {
        let keys = Array(Set(c.rows.flatMap { $0.values.keys })).sorted()
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        var text = "# Carlume fault snapshot: \(c.reason)\n# Warning raised at \(iso.string(from: c.started)); 60 s before and 30 s after. Temperatures in °C, distances in km.\n"
        text += (["time", "seconds_from_warning"] + keys).joined(separator: ",") + "\n"
        for r in c.rows {
            let cells = [iso.string(from: r.time), String(format: "%.1f", r.time.timeIntervalSince(c.started))]
                + keys.map { k in r.values[k].map { String(format: "%g", $0) } ?? "" }
            text += cells.joined(separator: ",") + "\n"
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        let safe = c.reason.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(30)
        let url = Self.directory.appendingPathComponent("fault-\(f.string(from: c.started))-\(safe).csv")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}
