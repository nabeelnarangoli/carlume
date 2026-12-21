import Foundation

/// Groups for the "All data" screen.
enum PIDCategory: String, CaseIterable, Identifiable {
    case engine = "Engine"
    case fuelAir = "Fuel & air"
    case temperatures = "Temperatures"
    case electrical = "Electrical"
    case driving = "Driving & transmission"
    case emissions = "Emissions & oxygen sensors"
    case diagnostics = "Diagnostic status"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .engine: return "engine.combustion"
        case .fuelAir: return "fuelpump"
        case .temperatures: return "thermometer.medium"
        case .electrical: return "bolt.fill"
        case .driving: return "car.fill"
        case .emissions: return "aqi.medium"
        case .diagnostics: return "stethoscope"
        }
    }
}

/// One standard OBD-II live value (service/mode 01), as defined by SAE J1979.
struct PIDDef {
    let key: String
    let pid: UInt8
    let name: String
    let unit: String
    let bytes: Int
    let icon: String
    let category: PIDCategory
    let fast: Bool                          // read every round (the rest take turns)
    let text: ((Double) -> String)?         // for values that are a state, not a number
    let decode: ([Double]) -> Double
}

/// The full catalog of standard mode 01 values this app can read and explain.
/// On connect the app asks the car which of these it supports (bitmasks at 00, 20,
/// 40, 60, 80, A0, C0) and only reads those.
enum PIDCatalog {
    static let all: [PIDDef] = build()

    private static func pct(_ a: Double) -> Double { a * 100 / 255 }
    private static func trim(_ a: Double) -> Double { (a - 128) * 100 / 128 }
    private static func word(_ v: [Double]) -> Double { v[0] * 256 + v[1] }
    private static func signedWord(_ v: [Double]) -> Double {
        let raw = word(v)
        return raw >= 32768 ? raw - 65536 : raw
    }

    // swiftlint:disable function_body_length
    private static func build() -> [PIDDef] {
        var a: [PIDDef] = []
        func add(_ key: String, _ pid: UInt8, _ name: String, _ unit: String, _ bytes: Int, _ icon: String,
                 _ cat: PIDCategory, fast: Bool = false, text: ((Double) -> String)? = nil,
                 _ decode: @escaping ([Double]) -> Double) {
            a.append(PIDDef(key: key, pid: pid, name: name, unit: unit, bytes: bytes, icon: icon,
                            category: cat, fast: fast, text: text, decode: decode))
        }

        // Engine
        add("rpm", 0x0C, "Engine speed", "rpm", 2, "speedometer", .engine, fast: true) { word($0) / 4 }
        add("load", 0x04, "Engine load", "%", 1, "scalemass.fill", .engine, fast: true) { pct($0[0]) }
        add("abs_load", 0x43, "Absolute engine load", "%", 2, "scalemass", .engine) { word($0) * 100 / 255 }
        add("throttle", 0x11, "Throttle position", "%", 1, "pedal.accelerator.fill", .engine, fast: true) { pct($0[0]) }
        add("rel_throttle", 0x45, "Relative throttle position", "%", 1, "pedal.accelerator", .engine) { pct($0[0]) }
        add("throttle_b", 0x47, "Throttle position B", "%", 1, "pedal.accelerator", .engine) { pct($0[0]) }
        add("throttle_c", 0x48, "Throttle position C", "%", 1, "pedal.accelerator", .engine) { pct($0[0]) }
        add("pedal_d", 0x49, "Accelerator pedal D", "%", 1, "pedal.accelerator.fill", .engine) { pct($0[0]) }
        add("pedal_e", 0x4A, "Accelerator pedal E", "%", 1, "pedal.accelerator.fill", .engine) { pct($0[0]) }
        add("pedal_f", 0x4B, "Accelerator pedal F", "%", 1, "pedal.accelerator.fill", .engine) { pct($0[0]) }
        add("throttle_cmd", 0x4C, "Commanded throttle", "%", 1, "pedal.accelerator", .engine) { pct($0[0]) }
        add("rel_pedal", 0x5A, "Relative pedal position", "%", 1, "pedal.accelerator", .engine) { pct($0[0]) }
        add("timing", 0x0E, "Ignition timing advance", "°", 1, "bolt.fill", .engine) { $0[0] / 2 - 64 }
        add("run_time", 0x1F, "Time since engine start", "s", 2, "clock", .engine) { word($0) }
        add("demand_torque", 0x61, "Driver's demand torque", "%", 1, "gearshape.fill", .engine) { $0[0] - 125 }
        add("actual_torque", 0x62, "Actual engine torque", "%", 1, "gearshape.fill", .engine) { $0[0] - 125 }
        add("ref_torque", 0x63, "Engine reference torque", "Nm", 2, "gearshape", .engine) { word($0) }
        add("friction_torque", 0x8E, "Engine friction torque", "%", 1, "gearshape", .engine) { $0[0] - 125 }
        add("inj_timing", 0x5D, "Fuel injection timing", "°", 2, "syringe", .engine) { word($0) / 128 - 210 }

        // Fuel & air
        add("maf", 0x10, "Air flow (MAF)", "g/s", 2, "wind", .fuelAir, fast: true) { word($0) / 100 }
        add("map", 0x0B, "Intake manifold pressure", "kPa", 1, "barometer", .fuelAir) { $0[0] }
        add("baro", 0x33, "Barometric pressure", "kPa", 1, "barometer", .fuelAir) { $0[0] }
        add("stft1", 0x06, "Short-term fuel trim, bank 1", "%", 1, "drop.fill", .fuelAir) { trim($0[0]) }
        add("ltft1", 0x07, "Long-term fuel trim, bank 1", "%", 1, "drop.fill", .fuelAir) { trim($0[0]) }
        add("stft2", 0x08, "Short-term fuel trim, bank 2", "%", 1, "drop.fill", .fuelAir) { trim($0[0]) }
        add("ltft2", 0x09, "Long-term fuel trim, bank 2", "%", 1, "drop.fill", .fuelAir) { trim($0[0]) }
        add("fuel_pressure", 0x0A, "Fuel pressure", "kPa", 1, "gauge.with.dots.needle.67percent", .fuelAir) { $0[0] * 3 }
        add("rail_pressure_rel", 0x22, "Fuel rail pressure (to manifold)", "kPa", 2, "gauge.with.dots.needle.67percent", .fuelAir) { word($0) * 0.079 }
        add("rail_pressure", 0x23, "Fuel rail pressure", "kPa", 2, "gauge.with.dots.needle.67percent", .fuelAir) { word($0) * 10 }
        add("rail_pressure_abs", 0x59, "Fuel rail absolute pressure", "kPa", 2, "gauge.with.dots.needle.67percent", .fuelAir) { word($0) * 10 }
        add("fuel_level", 0x2F, "Fuel tank level", "%", 1, "fuelpump.fill", .fuelAir) { pct($0[0]) }
        add("fuel_rate", 0x5E, "Fuel consumption rate", "L/h", 2, "fuelpump", .fuelAir) { word($0) / 20 }
        add("cyl_fuel_rate", 0xA2, "Cylinder fuel rate", "mg/stroke", 2, "fuelpump", .fuelAir) { word($0) / 32 }
        add("ethanol", 0x52, "Ethanol in fuel", "%", 1, "leaf.fill", .fuelAir) { pct($0[0]) }
        add("lambda_cmd", 0x44, "Commanded air-fuel ratio (λ)", "λ", 2, "drop.triangle", .fuelAir) { word($0) * 2 / 65536 }
        add("fuel_system", 0x03, "Fuel system status", "", 2, "arrow.triangle.2.circlepath", .fuelAir,
            text: { v in
                switch Int(v) {
                case 1: return "Open loop (warming up)"
                case 2: return "Closed loop (normal)"
                case 4: return "Open loop (load / slowing)"
                case 8: return "Open loop (fault)"
                case 16: return "Closed loop (sensor fault)"
                default: return "Not reported"
                }
            }) { $0[0] }
        add("fuel_type", 0x51, "Fuel type", "", 1, "fuelpump", .fuelAir,
            text: { v in
                let names = [1: "Petrol", 2: "Methanol", 3: "Ethanol", 4: "Diesel", 5: "LPG", 6: "CNG",
                             7: "Propane", 8: "Electric", 9: "Bi-fuel petrol", 17: "Hybrid petrol", 19: "Hybrid diesel"]
                return names[Int(v)] ?? "Type \(Int(v))"
            }) { $0[0] }
        add("maf_a", 0x66, "Air flow sensor A", "g/s", 3, "wind", .fuelAir) { ($0[1] * 256 + $0[2]) / 32 }

        // Temperatures
        add("coolant", 0x05, "Coolant temperature", "°C", 1, "thermometer.medium", .temperatures, fast: true) { $0[0] - 40 }
        add("coolant_sensor1", 0x67, "Coolant temperature sensor 1", "°C", 2, "thermometer.medium", .temperatures) { $0[1] - 40 }
        add("intake_temp", 0x0F, "Intake air temperature", "°C", 1, "thermometer.low", .temperatures) { $0[0] - 40 }
        add("intake_sensor1", 0x68, "Intake air sensor 1", "°C", 2, "thermometer.low", .temperatures) { $0[1] - 40 }
        add("ambient", 0x46, "Outside air temperature", "°C", 1, "sun.max.fill", .temperatures) { $0[0] - 40 }
        add("oil_temp", 0x5C, "Engine oil temperature", "°C", 1, "oilcan.fill", .temperatures) { $0[0] - 40 }
        add("cat_b1s1", 0x3C, "Catalyst temperature B1 S1", "°C", 2, "flame.fill", .temperatures) { word($0) / 10 - 40 }
        add("cat_b2s1", 0x3D, "Catalyst temperature B2 S1", "°C", 2, "flame.fill", .temperatures) { word($0) / 10 - 40 }
        add("cat_b1s2", 0x3E, "Catalyst temperature B1 S2", "°C", 2, "flame", .temperatures) { word($0) / 10 - 40 }
        add("cat_b2s2", 0x3F, "Catalyst temperature B2 S2", "°C", 2, "flame", .temperatures) { word($0) / 10 - 40 }

        // Electrical
        add("module_voltage", 0x42, "Control module voltage", "V", 2, "bolt.fill", .electrical) { word($0) / 1000 }
        add("hybrid_battery", 0x5B, "Hybrid battery remaining", "%", 1, "bolt.car.fill", .electrical) { pct($0[0]) }

        // Driving & transmission
        add("speed", 0x0D, "Vehicle speed", "km/h", 1, "car.fill", .driving, fast: true) { $0[0] }
        add("gear", 0xA4, "Transmission gear", "", 4, "gearshape.2.fill", .driving) { Double(Int($0[1]) >> 4) }
        add("odometer", 0xA6, "Odometer", "km", 4, "road.lanes", .driving) {
            ($0[0] * 16_777_216 + $0[1] * 65_536 + $0[2] * 256 + $0[3]) / 10
        }
        add("aux_input", 0x1E, "Power take-off (PTO)", "", 1, "switch.2", .driving,
            text: { v in Int(v) & 1 == 1 ? "Active" : "Off" }) { $0[0] }

        // Emissions & oxygen sensors
        let o2Names = ["B1 S1", "B1 S2", "B1 S3", "B1 S4", "B2 S1", "B2 S2", "B2 S3", "B2 S4"]
        for i in 0..<8 {
            add("o2v_\(i + 1)", UInt8(0x14 + i), "O2 sensor \(o2Names[i]) voltage", "V", 2, "aqi.medium", .emissions) { $0[0] / 200 }
        }
        for i in 0..<8 {
            add("o2l_\(i + 1)", UInt8(0x24 + i), "O2 sensor \(i + 1) air-fuel ratio (λ)", "λ", 4, "aqi.medium", .emissions) { word($0) * 2 / 65536 }
        }
        for i in 0..<8 {
            add("o2c_\(i + 1)", UInt8(0x34 + i), "O2 sensor \(i + 1) λ (current type)", "λ", 4, "aqi.low", .emissions) { word($0) * 2 / 65536 }
        }
        add("egr_cmd", 0x2C, "Commanded EGR", "%", 1, "arrow.triangle.2.circlepath", .emissions) { pct($0[0]) }
        add("egr_error", 0x2D, "EGR error", "%", 1, "arrow.triangle.2.circlepath", .emissions) { trim($0[0]) }
        add("evap_purge", 0x2E, "Commanded EVAP purge", "%", 1, "cloud.fill", .emissions) { pct($0[0]) }
        add("evap_pressure", 0x32, "EVAP system vapour pressure", "Pa", 2, "cloud", .emissions) { signedWord($0) / 4 }
        add("evap_abs", 0x53, "EVAP absolute vapour pressure", "kPa", 2, "cloud", .emissions) { word($0) / 200 }
        add("evap_pressure2", 0x54, "EVAP vapour pressure (wide)", "Pa", 2, "cloud", .emissions) { signedWord($0) }
        add("sec_stft1", 0x55, "Short-term secondary O2 trim, bank 1", "%", 2, "drop", .emissions) { trim($0[0]) }
        add("sec_ltft1", 0x56, "Long-term secondary O2 trim, bank 1", "%", 2, "drop", .emissions) { trim($0[0]) }
        add("sec_stft2", 0x57, "Short-term secondary O2 trim, bank 2", "%", 2, "drop", .emissions) { trim($0[0]) }
        add("sec_ltft2", 0x58, "Long-term secondary O2 trim, bank 2", "%", 2, "drop", .emissions) { trim($0[0]) }
        add("sec_air", 0x12, "Secondary air status", "", 1, "wind", .emissions,
            text: { v in
                switch Int(v) {
                case 1: return "Upstream"
                case 2: return "Downstream of catalyst"
                case 4: return "Outside air / off"
                case 8: return "Pump on for diagnostics"
                default: return "Not reported"
                }
            }) { $0[0] }

        // Diagnostic status
        add("dist_mil", 0x21, "Distance with check engine light on", "km", 2, "road.lanes", .diagnostics) { word($0) }
        add("dist_cleared", 0x31, "Distance since codes cleared", "km", 2, "road.lanes", .diagnostics) { word($0) }
        add("warmups", 0x30, "Warm-ups since codes cleared", "", 1, "thermometer.sun", .diagnostics) { $0[0] }
        add("time_mil", 0x4D, "Time with check engine light on", "min", 2, "clock.badge.exclamationmark", .diagnostics) { word($0) }
        add("time_cleared", 0x4E, "Time since codes cleared", "min", 2, "clock", .diagnostics) { word($0) }
        add("obd_standard", 0x1C, "OBD standard", "", 1, "checkmark.seal", .diagnostics,
            text: { v in
                let names = [1: "OBD-II (California)", 2: "OBD (EPA)", 3: "OBD and OBD-II", 4: "OBD-I", 5: "Not OBD",
                             6: "EOBD (Europe)", 7: "EOBD and OBD-II", 8: "EOBD and OBD", 9: "EOBD, OBD and OBD-II",
                             10: "JOBD (Japan)", 11: "JOBD and OBD-II", 12: "JOBD and EOBD", 13: "JOBD, EOBD and OBD-II"]
                return names[Int(v)] ?? "Standard \(Int(v))"
            }) { $0[0] }
        return a
    }
}
