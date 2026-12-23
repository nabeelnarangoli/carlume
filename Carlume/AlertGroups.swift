import Foundation

/// The warnings that are active right now, ready to show: the same problem on bank 1 and bank 2
/// (fuel trims, for example) becomes one alert, and urgent ones come first.
struct AlertGroup: Identifiable, Equatable {
    let id: String
    let level: AlertLevel
    let title: String
    let detail: String?
    let advice: String

    var isUrgent: Bool { level == .danger }
    /// Changes when the alert gets worse, so it pops up again.
    var popupKey: String { "\(id)#\(level.rawValue)" }
    var label: String { isUrgent ? "Urgent!" : "Warning" }

    static func from(_ active: [String: Finding]) -> [AlertGroup] {
        var buckets: [String: [(key: String, finding: Finding)]] = [:]
        for (key, f) in active where f.level != .info {
            let banked = f.message.lowercased().contains("bank") && (key.hasSuffix("1") || key.hasSuffix("2"))
            buckets[banked ? String(key.dropLast()) : key, default: []].append((key, f))
        }
        let groups: [AlertGroup] = buckets.map { id, members in
            let sorted = members.sorted { $0.key < $1.key }
            let worst: AlertLevel = sorted.contains { $0.finding.level == .danger } ? .danger : .warning
            let first = sorted[0].finding
            guard sorted.count > 1 else {
                return AlertGroup(id: id, level: worst, title: first.message, detail: nil, advice: first.advice)
            }
            // "Long-term fuel trim, bank 1 low: -26 % (limit -15)" becomes
            // "Long-term fuel trim low on both banks" with "Bank 1: -26 % (limit -15)" lines under it.
            let head = first.message.components(separatedBy: ":").first ?? first.message
            let name = head.replacingOccurrences(of: ", bank 1", with: "").replacingOccurrences(of: ", bank 2", with: "")
            let lines = sorted.map { m -> String in
                let parts = m.finding.message.components(separatedBy: ":")
                let value = parts.count > 1 ? parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces) : m.finding.message
                return "Bank \(m.key.last.map(String.init) ?? ""): \(value)"
            }
            return AlertGroup(id: id, level: worst, title: name + " on both banks",
                              detail: lines.joined(separator: "\n"), advice: first.advice)
        }
        return groups.sorted { ($0.isUrgent ? 0 : 1, $0.id) < ($1.isUrgent ? 0 : 1, $1.id) }
    }
}
