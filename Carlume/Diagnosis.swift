import Foundation
import SwiftUI

// MARK: - "Safe to drive?" and a rough repair cost for each fault code

enum DriveVerdict: Int, Comparable {
    case driveOn = 0, bookSoon, bookToday, stopNow

    static func < (a: DriveVerdict, b: DriveVerdict) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .driveOn: return "Drive on"
        case .bookSoon: return "Book a garage"
        case .bookToday: return "Garage today"
        case .stopNow: return "Stop now"
        }
    }

    var explanation: String {
        switch self {
        case .driveOn: return "Safe to drive. Get it fixed when it suits you."
        case .bookSoon: return "Safe to drive for now. Book a garage within a few days."
        case .bookToday: return "Drive gently and only as far as you need to. Get it checked today."
        case .stopNow: return "Pull over safely and switch off the engine. Driving on can badly damage it."
        }
    }

    var icon: String {
        switch self {
        case .driveOn: return "checkmark.circle.fill"
        case .bookSoon: return "calendar.badge.clock"
        case .bookToday: return "exclamationmark.triangle.fill"
        case .stopNow: return "octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .driveOn: return .green
        case .bookSoon: return .yellow
        case .bookToday: return .orange
        case .stopNow: return .red
        }
    }
}

enum Diagnosis {
    /// Codes where carrying on can wreck the engine or gearbox.
    private static let stopNow: Set<String> = ["P0217", "P0218", "P0520", "P0521", "P0522", "P0523", "P0524", "P1258"]

    static func verdict(for code: DTCInfo) -> DriveVerdict {
        if stopNow.contains(code.code) { return .stopNow }
        switch code.severity {
        case .high: return .bookToday
        case .medium: return .bookSoon
        case .low: return .driveOn
        }
    }

    /// The worst verdict among the codes now in the car.
    static func overall(_ codes: [DTCInfo]) -> DriveVerdict? {
        codes.map(verdict(for:)).max()
    }

    /// Rough parts-and-labour range in US dollars for the usual repair, before local prices.
    /// Ranges, not quotes: one code can have several causes.
    private static let costs: [(from: String, to: String, low: Double, high: Double, what: String)] = [
        ("P0100", "P0104", 120, 400, "air flow sensor (often just cleaning)"),
        ("P0110", "P0114", 50, 200, "intake air temperature sensor"),
        ("P0115", "P0119", 100, 300, "coolant temperature sensor"),
        ("P0125", "P0128", 200, 500, "thermostat"),
        ("P0130", "P0167", 150, 450, "oxygen sensor"),
        ("P0171", "P0175", 100, 600, "vacuum leak, air flow sensor or fuel pressure"),
        ("P0217", "P0217", 300, 1_500, "cooling system repair"),
        ("P0218", "P0218", 300, 2_000, "transmission cooling"),
        ("P0300", "P0312", 150, 800, "spark plugs or ignition coils"),
        ("P0325", "P0334", 150, 500, "knock sensor"),
        ("P0335", "P0349", 150, 450, "crankshaft or camshaft sensor"),
        ("P0400", "P0409", 200, 700, "EGR valve"),
        ("P0420", "P0434", 900, 2_500, "catalytic converter"),
        ("P0440", "P0457", 50, 600, "fuel vapour system (sometimes just the fuel cap)"),
        ("P0500", "P0503", 120, 350, "vehicle speed sensor"),
        ("P0505", "P0507", 100, 450, "idle control or throttle body cleaning"),
        ("P0520", "P0524", 150, 1_500, "oil pressure sensor or oil pump"),
        ("P0562", "P0563", 150, 800, "battery or alternator"),
        ("P0600", "P0699", 200, 1_200, "engine computer or wiring"),
        ("P0700", "P0799", 200, 3_000, "transmission repair"),
        ("C0035", "C0050", 150, 350, "wheel speed sensor"),
        ("U0100", "U0199", 100, 800, "wiring, battery or a module"),
    ]

    /// A rough cost in the local currency, or nil when it varies too much to say.
    static func cost(for code: String) -> (text: String, what: String)? {
        for c in costs where code >= c.from && code <= c.to && code.first == c.from.first {
            return (RegionStore.shared.costText(usdLow: c.low, usdHigh: c.high), c.what)
        }
        return nil
    }
}

// MARK: - Readiness monitors (mode 01 PID 01): used-car check and inspection readiness

/// One self-test the engine computer runs while you drive. After codes are cleared or the
/// battery is disconnected, they all start again as "not complete".
struct Monitor: Identifiable {
    let name: String
    let complete: Bool
    var id: String { name }
}

struct Readiness {
    let milOn: Bool
    let codeCount: Int
    let monitors: [Monitor]          // only the ones this car supports

    var incomplete: [Monitor] { monitors.filter { !$0.complete } }

    /// Decodes A, B, C, D of 01 01 (SAE J1979).
    init?(_ bytes: [UInt8]?) {
        guard let b = bytes, b.count >= 4 else { return nil }
        let a = b[0], bb = b[1], c = b[2], d = b[3]
        milOn = a & 0x80 != 0
        codeCount = Int(a & 0x7F)
        var list: [Monitor] = []
        // B: continuous monitors. Low nibble = supported, high nibble = not complete.
        let continuous = [(0, "Misfire"), (1, "Fuel system"), (2, "Components")]
        for (bit, name) in continuous where bb & (1 << bit) != 0 {
            list.append(Monitor(name: name, complete: bb & (1 << (bit + 4)) == 0))
        }
        let diesel = bb & 0x08 != 0
        let names: [(Int, String)] = diesel
            ? [(0, "Catalyst (NMHC)"), (1, "NOx / SCR"), (3, "Boost pressure"), (5, "Exhaust gas sensor"),
               (6, "Particulate filter"), (7, "EGR / VVT")]
            : [(0, "Catalyst"), (1, "Heated catalyst"), (2, "Fuel vapour (EVAP)"), (3, "Secondary air"),
               (5, "Oxygen sensor"), (6, "Oxygen sensor heater"), (7, "EGR / VVT")]
        for (bit, name) in names where c & (1 << bit) != 0 {
            list.append(Monitor(name: name, complete: d & (1 << bit) == 0))
        }
        monitors = list
    }
}

/// What an inspection or roadworthiness test looks at, by country.
struct InspectionRule {
    let testName: String
    let maxIncomplete: Int?      // nil = monitors aren't part of the test
    let noStoredCodes: Bool
    let note: String

    static func forCountry(_ code: String, modelYear: Int?) -> InspectionRule {
        switch code {
        case "US":
            let allowed = (modelYear ?? 2001) >= 2001 ? 1 : 2
            return InspectionRule(testName: "smog / emissions check", maxIncomplete: allowed, noStoredCodes: false,
                                  note: "Most US states fail a car with the check engine light on or more than \(allowed) self-test not complete. Rules differ by state.")
        case "CA":
            return InspectionRule(testName: "emissions test", maxIncomplete: 1, noStoredCodes: false,
                                  note: "Where a province still tests emissions, the check engine light must be off and the self-tests complete.")
        case "GB":
            return InspectionRule(testName: "MOT", maxIncomplete: nil, noStoredCodes: false,
                                  note: "An MOT fails a car whose engine warning light stays on.")
        case "IE":
            return InspectionRule(testName: "NCT", maxIncomplete: nil, noStoredCodes: false,
                                  note: "The NCT fails a car whose engine warning light stays on.")
        case "DE", "AT":
            return InspectionRule(testName: "TÜV / HU", maxIncomplete: 0, noStoredCodes: true,
                                  note: "The emissions part reads the engine computer: warning light off, no stored codes, self-tests complete.")
        case "FR": return generic("contrôle technique")
        case "ES": return generic("ITV")
        case "IT": return generic("revisione")
        case "NL": return generic("APK")
        case "JP": return generic("shaken")
        case "AU": return generic("roadworthy or registration inspection")
        case "NZ": return generic("WoF")
        case "AE", "SA", "QA", "KW", "BH", "OM":
            return InspectionRule(testName: "vehicle inspection for registration", maxIncomplete: nil, noStoredCodes: true,
                                  note: "Inspection centres check that no warning lights are on and may read the engine computer for codes.")
        default:
            return generic("roadworthiness test")
        }
    }

    private static func generic(_ name: String) -> InspectionRule {
        InspectionRule(testName: name, maxIncomplete: 0, noStoredCodes: true,
                       note: "Testing centres check that the engine warning light is off, and many read the engine computer.")
    }
}

enum InspectionResult {
    case ready, notReady([String]), unknown

    static func check(_ r: Readiness?, storedCodes: Int, rule: InspectionRule) -> InspectionResult {
        guard let r else { return .unknown }
        var problems: [String] = []
        if r.milOn { problems.append("The check engine light is on.") }
        if rule.noStoredCodes && storedCodes > 0 { problems.append("\(storedCodes) fault code\(storedCodes == 1 ? " is" : "s are") stored.") }
        if let max = rule.maxIncomplete, r.incomplete.count > max {
            problems.append("\(r.incomplete.count) self-test\(r.incomplete.count == 1 ? " isn't" : "s aren't") complete yet: \(r.incomplete.map(\.name).joined(separator: ", ")). Drive normally for a few days, with motorway and town driving, and check again.")
        }
        return problems.isEmpty ? .ready : .notReady(problems)
    }
}

/// Signs that someone cleared the fault codes not long ago (for example before selling the car).
/// Disconnecting or replacing the battery looks the same, so this is a reason to ask, not proof.
enum UsedCarCheck {
    struct Result {
        let suspicious: Bool
        let reasons: [String]
    }

    static func check(_ r: Readiness?, distanceSinceClearKm: Double?, warmupsSinceClear: Double?,
                      minutesSinceClear: Double?) -> Result? {
        guard r != nil || distanceSinceClearKm != nil || warmupsSinceClear != nil else { return nil }
        var reasons: [String] = []
        if let d = distanceSinceClearKm, d < 160 {
            reasons.append("Only \(Units.distText(d)) driven since the codes were last cleared.")
        }
        if let w = warmupsSinceClear, w < 10 {
            reasons.append("Only \(Int(w)) engine warm-ups since the codes were last cleared.")
        }
        if let m = minutesSinceClear, m < 600 {
            reasons.append("Codes were cleared about \(Int((m / 60).rounded())) engine hours ago.")
        }
        if let r, r.incomplete.count >= 2 {
            reasons.append("\(r.incomplete.count) self-tests aren't complete, which is what clearing codes leaves behind.")
        }
        return Result(suspicious: !reasons.isEmpty, reasons: reasons)
    }
}
