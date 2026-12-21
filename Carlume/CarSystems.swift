import Foundation

/// The parts of the car the 3D view shows, and how codes and live warnings map onto them.
enum CarPart: String, CaseIterable, Identifiable {
    case engine, cooling, intake, fuel, exhaust, transmission, battery, computer, wheels, body

    var id: String { rawValue }

    var name: String {
        switch self {
        case .engine: return "Engine & ignition"
        case .cooling: return "Cooling (radiator, thermostat, fan)"
        case .intake: return "Air intake & throttle"
        case .fuel: return "Fuel system & tank"
        case .exhaust: return "Exhaust, catalyst & O2 sensors"
        case .transmission: return "Transmission & drivetrain"
        case .battery: return "Battery & charging"
        case .computer: return "Computers & network"
        case .wheels: return "Wheels, brakes & ABS"
        case .body: return "Body & cabin electrics"
        }
    }

    var icon: String {
        switch self {
        case .engine: return "engine.combustion"
        case .cooling: return "thermometer.medium"
        case .intake: return "wind"
        case .fuel: return "fuelpump"
        case .exhaust: return "aqi.medium"
        case .transmission: return "gearshape.2"
        case .battery: return "minus.plus.batteryblock"
        case .computer: return "cpu"
        case .wheels: return "circle.circle"
        case .body: return "car.side"
        }
    }

    /// Live values that show this part is working.
    var liveKeys: [String] {
        switch self {
        case .engine: return ["rpm", "load", "timing", "run_time"]
        case .cooling: return ["coolant"]
        case .intake: return ["maf", "map", "intake_temp", "throttle"]
        case .fuel: return ["fuel_level", "stft1", "ltft1", "stft2", "ltft2", "fuel_system"]
        case .exhaust: return ["cat_b1s1", "cat_b2s1", "o2v_1", "o2v_2", "o2v_5", "o2v_6"]
        case .transmission: return ["trans_temp", "gear"]
        case .battery: return ["battery_v", "module_voltage"]
        case .computer: return ["module_voltage", "dtc_count"]
        case .wheels: return ["speed"]
        case .body: return ["ambient"]
        }
    }
}

enum PartStatus: Int, Comparable {
    case noData = 0, ok = 1, watch = 2, fault = 3

    static func < (a: PartStatus, b: PartStatus) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .noData: return "No data"
        case .ok: return "Working"
        case .watch: return "Watch"
        case .fault: return "Fault"
        }
    }
}

struct PartReport: Equatable {
    var status: PartStatus = .noData
    var reasons: [String] = []
}

enum CarSystems {
    /// Which part(s) a fault code belongs to. Based on the SAE J2012 code ranges.
    static func parts(for code: String) -> [CarPart] {
        let c = Array(code.uppercased())
        guard c.count == 5 else { return [.computer] }
        let sub = String(c[1...4])                     // e.g. "0420"
        let n = Int(sub, radix: 16) ?? 0
        switch c[0] {
        case "B": return [.body]
        case "C": return [.wheels]
        case "U":
            switch sub {
            case "0100": return [.computer, .engine]
            case "0101": return [.computer, .transmission]
            case "0121": return [.computer, .wheels]
            case "0140": return [.computer, .body]
            default: return [.computer]
            }
        default: break      // P codes below
        }
        // Manufacturer and newer generic P codes
        if c[1] == "1" || c[1] == "3" { return [.engine] }
        if c[1] == "2" {
            switch n {
            case 0x2096...0x2099: return [.exhaust]
            case 0x2000...0x2095: return [.exhaust]
            case 0x2100...0x2199: return [.intake]
            case 0x2227...0x2231: return [.intake]
            case 0x2400...0x2499: return [.fuel]
            case 0x2500...0x2504: return [.battery]
            case 0x2700...0x27FF: return [.transmission]
            default: return [.engine]
            }
        }
        // Generic P0 codes (sub = "0xxx"); n is the hex value, compare with hex ranges
        if sub.hasPrefix("0A") || sub.hasPrefix("0B") || sub.hasPrefix("0C") { return [.battery] }   // hybrid
        switch n {
        case 0x0010...0x0025: return [.engine]           // camshaft timing
        case 0x0026...0x0029: return [.engine]
        case 0x0030...0x0067: return [.exhaust]          // O2 heaters
        case 0x0068...0x0099: return [.intake, .fuel]
        case 0x0100...0x0114: return [.intake]           // MAF, MAP, intake air temp
        case 0x0115...0x0119, 0x0125...0x0128: return [.cooling]
        case 0x0120...0x0124: return [.intake]           // throttle position
        case 0x0130...0x0167: return [.exhaust]          // O2 sensors
        case 0x0170...0x0199: return [.fuel]             // fuel trim, fuel temp
        case 0x0217: return [.cooling]
        case 0x0218: return [.transmission]
        case 0x0200...0x0233: return [.fuel]             // injectors, fuel pump
        case 0x0234...0x0299: return [.intake]           // turbo / boost
        case 0x0300...0x0399: return [.engine]           // misfire, ignition, crank/cam, knock
        case 0x0400...0x0439: return [.exhaust]          // EGR, secondary air, catalyst
        case 0x0460...0x0464: return [.fuel]
        case 0x0440...0x045F, 0x0465...0x0479: return [.fuel]   // EVAP
        case 0x0480...0x0485: return [.cooling]          // cooling fans
        case 0x0486...0x0499: return [.fuel]
        case 0x0500...0x0503: return [.wheels]           // vehicle speed sensor
        case 0x0505...0x0519: return [.intake]           // idle control
        case 0x0520...0x0529: return [.engine]           // oil pressure
        case 0x0530...0x0539: return [.body]             // A/C
        case 0x0560...0x0564: return [.battery]
        case 0x0565...0x0579: return [.body]             // cruise control
        case 0x0597...0x0599: return [.cooling]          // thermostat heater
        case 0x0620...0x0626: return [.battery]          // alternator
        case 0x0600...0x0699: return [.computer]
        case 0x0700...0x0999: return [.transmission]
        default: return [.engine]
        }
    }

    /// Which part a live warning belongs to.
    static func part(forAlert key: String) -> CarPart? {
        let k = key.replacingOccurrences(of: "health:", with: "").replacingOccurrences(of: "limit:", with: "")
        switch k {
        case "overheat", "coolant_high", "slow_warmup", "running_cold", "swing", "rise_fast", "sudden_drop": return .cooling
        case "not_charging", "battery_low", "volts_high": return .battery
        case "ltft1", "ltft2": return .fuel
        case "intake_temp": return .intake
        case "trans_temp": return .transmission
        case "rpm": return .engine
        default: return nil
        }
    }

    /// Status of every part from the codes, live warnings and which live values arrive.
    static func evaluate(codes: [DTCInfo], active: [String: Finding], values: [String: Reading],
                         connected: Bool, milOn: Bool?) -> [CarPart: PartReport] {
        var out: [CarPart: PartReport] = [:]
        for part in CarPart.allCases {
            let live = part.liveKeys.contains { values[$0]?.value != nil && values[$0]?.note == nil }
            out[part] = PartReport(status: connected && live ? .ok : .noData, reasons: [])
        }
        if connected {
            // Parts without their own live value still count as working when the car talks.
            for part in [CarPart.computer, .body] where out[part]?.status == .noData {
                out[part]?.status = .ok
            }
        }
        func raise(_ part: CarPart, _ status: PartStatus, _ reason: String) {
            var r = out[part] ?? PartReport()
            if status > r.status { r.status = status }
            if !r.reasons.contains(reason) { r.reasons.append(reason) }
            out[part] = r
        }
        for code in codes {
            let status: PartStatus = code.kind == "pending" ? .watch : .fault
            let label = code.kind == "pending" ? "Pending code" : "Code"
            for target in CarSystems.parts(for: code.code) {
                raise(target, status, "\(label) \(code.code): \(code.text)")
            }
        }
        for (key, finding) in active where finding.level != .info {
            if let target = CarSystems.part(forAlert: key) {
                raise(target, finding.level == .danger ? .fault : .watch, finding.message)
            }
        }
        if milOn == true && !codes.contains(where: { $0.kind != "pending" }) {
            raise(.engine, .watch, "Check engine light is on")
        }
        return out
    }
}
