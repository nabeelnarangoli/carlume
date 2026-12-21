import Foundation

/// READ-ONLY GUARD. Every command the app sends to the reader passes through here.
///
/// Only these OBD request types are allowed out:
///   01 live data, 02 freeze frame, 03 stored codes, 07 pending codes,
///   09 vehicle info, 0A permanent codes, 22 read one manufacturer value.
/// Clearing codes (04) and every write, control or programming request is refused,
/// whatever any other part of the app asks for. "AT" commands are settings of the
/// reader itself and never reach the car; only a short list of them is allowed too.
enum ReadOnlyGuard {
    static let allowedModes: Set<String> = ["01", "02", "03", "07", "09", "0A", "22"]
    static let safeATPrefixes = ["ATZ", "ATE", "ATL", "ATS", "ATH", "ATAT", "ATI", "ATDPN", "ATRV", "ATCAF"]

    static func isAllowed(_ command: String) -> Bool {
        let c = command.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if c.hasPrefix("AT") {
            return safeATPrefixes.contains { c.hasPrefix($0) }
        }
        guard c.count >= 2, c.allSatisfy({ $0.isHexDigit }) else { return false }
        return allowedModes.contains(String(c.prefix(2)))
    }
}
