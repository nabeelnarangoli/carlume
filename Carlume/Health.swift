import Foundation

enum AlertLevel: String, Codable {
    case info, warning, danger
}

struct Finding: Equatable {
    let level: AlertLevel
    let message: String
    let advice: String
}

/// Early warnings from live data, before (or without) a fault code.
///
/// Built around a failed thermostat and a slow coolant leak: the engine computer often
/// sets no code until it's too late, but coolant temperature behaves oddly first.
/// Thresholds come from Settings (UserDefaults) so they can be tuned.
final class Health {
    struct Config {
        var coolantWarn = 108.0, coolantDanger = 115.0
        var warmupTarget = 80.0, warmupMaxMin = 15.0
        var warmLow = 75.0, runningColdMin = 3.0, runningColdSpeed = 40.0
        var swingWindowMin = 5.0, swingMax = 15.0
        var riseFrom = 95.0, riseFastC = 8.0, riseWindowS = 60.0
        var suddenDropC = 15.0, suddenDropS = 30.0
        var batteryRunningMin = 13.0, batteryOffMin = 12.2, batteryMax = 15.2, batteryHoldS = 60.0

        static func fromSettings() -> Config {
            let d = UserDefaults.standard
            var c = Config()
            c.coolantWarn = d.double(forKey: AppSettings.coolantWarn)
            c.coolantDanger = d.double(forKey: AppSettings.coolantDanger)
            c.warmupMaxMin = d.double(forKey: AppSettings.warmupMaxMin)
            c.swingMax = d.double(forKey: AppSettings.swingMax)
            c.batteryRunningMin = d.double(forKey: AppSettings.batteryRunningMin)
            // Cold countries: an engine can take much longer to warm up on a freezing morning.
            if RegionStore.shared.climate == .cold { c.warmupMaxMin += 10 }
            return c
        }
    }

    static let coolAdvice = "When the engine is cold, check the coolant reservoir level and look under the car for drips or green/orange residue. Book a cooling system check (thermostat, water pump, hoses)."
    static let stopAdvice = "Pull over safely and switch off. Don't open the radiator cap while hot. Check coolant once cool."

    var c = Config()
    private var samples: [(t: Double, v: Double)] = []
    private var ownRunStart: Double?
    private var reachedWarm = false
    private var warmSince = 0.0
    private var since: [String: Double] = [:]
    private(set) var active: [String: Finding] = [:]

    func resetDrive() {
        samples = []
        ownRunStart = nil
        reachedWarm = false
        warmSince = 0
        since = [:]
        active = [:]
    }

    private func hold(_ key: String, _ cond: Bool, _ now: Double, _ seconds: Double) -> Bool {
        guard cond else { since[key] = nil; return false }
        let start = since[key] ?? now
        since[key] = start
        return now - start >= seconds
    }

    private func f(_ x: Double) -> String { String(format: "%.0f", x) }
    private func t(_ c: Double) -> String { Units.tempText(c) }
    private func v(_ x: Double) -> String { String(format: "%.1f", x) }

    func update(_ values: [String: Double], now: Double = Date().timeIntervalSince1970) -> [String: Finding] {
        let coolant = values["coolant"]
        let rpm = values["rpm"]
        let speed = values["speed"] ?? 0
        let volts = values["battery_v"] ?? values["module_voltage"]
        let running = (rpm ?? 0) > 400
        var found: [String: Finding] = [:]

        var runS = 0.0
        if running {
            if ownRunStart == nil { ownRunStart = now }
            runS = values["run_time"] ?? (now - (ownRunStart ?? now))
        } else if ownRunStart != nil && rpm != nil {
            resetDrive()        // engine stopped: next start is a new drive
        }

        if let coolant, running {
            samples.append((now, coolant))
            samples.removeAll { now - $0.t > c.swingWindowMin * 60 }
            if coolant >= c.warmupTarget && !reachedWarm {
                reachedWarm = true
                warmSince = now
            }
        }

        if let coolant {
            if coolant >= c.coolantDanger {
                found["overheat"] = Finding(level: .danger, message: "Engine overheating: coolant \(t(coolant))",
                                            advice: Health.stopAdvice)
            } else if coolant >= c.coolantWarn || (active["coolant_high"] != nil && coolant >= c.coolantWarn - 2) {
                found["coolant_high"] = Finding(level: .warning, message: "Coolant temperature high: \(t(coolant))",
                    advice: "Drive gently, turn the A/C off if it keeps rising, and stop if it reaches \(t(c.coolantDanger)). " + Health.coolAdvice)
            }
        }

        if let coolant, running {
            // thermostat stuck open: slow warm-up
            if !reachedWarm && runS >= c.warmupMaxMin * 60 {
                found["slow_warmup"] = Finding(level: .warning,
                    message: "Engine still not warm after \(f(runS / 60)) min (\(t(coolant))). Thermostat may be stuck open.",
                    advice: Health.coolAdvice)
            }
            // cooled down while driving
            let cold = reachedWarm && coolant < c.warmLow && speed >= c.runningColdSpeed
            if hold("running_cold", cold, now, c.runningColdMin * 60)
                || (active["running_cold"] != nil && reachedWarm && coolant < c.warmLow + 3) {
                found["running_cold"] = Finding(level: .warning,
                    message: "Engine cooled to \(t(coolant)) while driving. Thermostat may be stuck open, or coolant is low.",
                    advice: Health.coolAdvice)
            }
            // swings and fast rises only once the engine has been warm for 2 minutes
            let settled = reachedWarm && now - warmSince >= 120
            if settled && samples.count > 5 {
                let temps = samples.map { $0.v }
                let lo = temps.min() ?? coolant, hi = temps.max() ?? coolant
                if now - samples[0].t >= c.swingWindowMin * 60 * 0.8 && hi - lo > c.swingMax {
                    found["swing"] = Finding(level: .warning,
                        message: "Coolant temperature swinging \(t(lo))–\(t(hi)) in the last \(f(c.swingWindowMin)) min. Possible sticking thermostat, low coolant or air in the system.",
                        advice: Health.coolAdvice)
                }
                let recent = samples.filter { now - $0.t <= c.riseWindowS && $0.t >= warmSince + 120 }.map { $0.v }
                if let low = recent.min(), coolant >= c.riseFrom, coolant - low >= c.riseFastC {
                    found["rise_fast"] = Finding(level: .warning,
                        message: "Coolant temperature rising fast: \(t(low)) → \(t(coolant)) in \(f(c.riseWindowS)) s.",
                        advice: Health.coolAdvice)
                }
            }
            // sudden drop on a warm engine: sensor may be in steam/air (low coolant)
            if reachedWarm {
                let window = samples.filter { now - $0.t <= c.suddenDropS }.map { $0.v }
                if let top = window.max(), top - coolant >= c.suddenDropC {
                    found["sudden_drop"] = Finding(level: .warning,
                        message: "Coolant temperature dropped suddenly: \(t(top)) → \(t(coolant)). This can happen when coolant is low and the sensor sits in steam or air.",
                        advice: "Check the coolant level as soon as it's safe (engine cold). " + Health.coolAdvice)
                }
            }
        }

        if let volts {
            let startedAWhile = running && runS >= 30
            if hold("not_charging", startedAWhile && volts < c.batteryRunningMin, now, c.batteryHoldS) {
                found["not_charging"] = Finding(level: .warning,
                    message: "Battery not charging properly: \(v(volts)) V with the engine running.",
                    advice: "Get the alternator, its belt and the battery tested soon; the car may stop or not restart.")
            }
            if hold("battery_low", !running && volts < c.batteryOffMin, now, c.batteryHoldS) {
                found["battery_low"] = Finding(level: .warning, message: "Battery low: \(v(volts)) V with the engine off.",
                                               advice: "Get the battery tested; it may not start the car next time.")
            }
            if hold("volts_high", volts > c.batteryMax, now, 10) {
                found["volts_high"] = Finding(level: .warning, message: "Charging voltage too high: \(v(volts)) V.",
                                              advice: "Get the alternator / voltage regulator checked; it can damage the battery.")
            }
        }

        active = found
        return found
    }
}
