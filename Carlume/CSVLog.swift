import Foundation

/// Writes one row of values per second to a daily CSV file, plus an events file.
/// Find them in the Files app: On My iPhone > Carlume > logs.
final class CSVLog {
    let dir: URL
    let columns: [String]
    private let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    private let timeFormat: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f
    }()

    init(columns: [String]) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.columns = columns
    }

    private func append(_ line: String, to url: URL, header: String) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? (header + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        handle.write(Data((line + "\n").utf8))
    }

    private func csv(_ s: String) -> String {
        s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    func row(_ values: [String: Double]) {
        let now = Date()
        let url = dir.appendingPathComponent("\(dayFormat.string(from: now)).csv")
        let cells = [timeFormat.string(from: now)] + columns.map { k in values[k].map { String(format: "%g", $0) } ?? "" }
        append(cells.joined(separator: ","), to: url, header: (["time"] + columns).joined(separator: ","))
    }

    func event(_ type: String, _ detail: String) {
        let url = dir.appendingPathComponent("events.csv")
        append([timeFormat.string(from: Date()), csv(type), csv(detail)].joined(separator: ","), to: url, header: "time,type,detail")
    }
}
