import Foundation

// MARK: - Early overheat warning, learned from this car

/// Learns how this car normally warms up and how hot it normally runs, then warns when
/// a drive is clearly different, before the temperature reaches the fixed warning level.
/// A sticking thermostat or a slow coolant leak usually shows up here first.
///
/// What it keeps (on the phone only): the minutes each cold start took to warm up and
/// the usual running temperature of each drive, the last 20 of each.
final class WarmupLearner {
    private enum Key {
        static let warmup = "learn.warmupMinutes"
        static let running = "learn.runningTemps"
        static let pending = "learn.pendingRunning"
    }
    static let minDrives = 3
    static let warmTarget = 80.0          // °C counted as warm
    static let coldStartMax = 50.0        // a start below this counts as a cold start (more on hot days)

    private(set) var warmupHistory: [Double] = []
    private(set) var runningHistory: [Double] = []

    // This drive
    private var driveStart: Date?
    private var coldStart = false
    private var warmRecorded = false
    private var warmSamples: [(t: Date, v: Double)] = []   // the last 10 minutes, for "running hot"
    private var driveWarm: [Double] = []                    // the whole drive, for its usual temperature

    init() { reload() }

    /// Each vehicle learns on its own; this loads the one in use.
    func reload() {
        resetDrive()
        let d = UserDefaults.standard
        let k = VehicleStore.shared.learningKey
        if d.object(forKey: Key.warmup + k) == nil, d.object(forKey: Key.running + k) == nil,
           d.object(forKey: Key.warmup) != nil || d.object(forKey: Key.running) != nil {
            // Learned before each vehicle had its own: it belongs to the vehicle in use now.
            d.set(d.array(forKey: Key.warmup), forKey: Key.warmup + k)
            d.set(d.array(forKey: Key.running), forKey: Key.running + k)
            d.removeObject(forKey: Key.warmup)
            d.removeObject(forKey: Key.running)
        }
        warmupHistory = d.array(forKey: Key.warmup + k) as? [Double] ?? []
        runningHistory = d.array(forKey: Key.running + k) as? [Double] ?? []
        // A drive the app couldn't finish (reader lost power, app closed): keep what it saw.
        if let v = d.object(forKey: Key.pending + k) as? Double {
            d.removeObject(forKey: Key.pending + k)
            remember(v, in: &runningHistory)
        }
    }

    var ready: Bool { warmupHistory.count >= Self.minDrives || runningHistory.count >= Self.minDrives }
    var usualWarmup: Double? { warmupHistory.count >= Self.minDrives ? median(warmupHistory) : nil }
    var usualRunning: Double? { runningHistory.count >= Self.minDrives ? median(runningHistory) : nil }
    var drivesLearned: Int { max(warmupHistory.count, runningHistory.count) }

    func forget() {
        warmupHistory = []
        runningHistory = []
        resetDrive()
        UserDefaults.standard.removeObject(forKey: Key.pending + VehicleStore.shared.learningKey)
        save()
    }

    private func resetDrive() {
        driveStart = nil
        coldStart = false
        warmRecorded = false
        warmSamples = []
        driveWarm = []
    }

    /// Called every round with fresh numbers. `learn` is false in Demo mode, so the pretend
    /// car never changes what the app learned about the real one.
    func update(_ values: [String: Double], warnAt: Double, learn: Bool, now: Date = Date()) -> [String: Finding] {
        let speed = values["speed"] ?? 0
        guard let coolant = values["coolant"], let rpm = values["rpm"] else { return [:] }
        var found: [String: Finding] = [:]

        if rpm > 400 {
            if driveStart == nil {
                resetDrive()
                driveStart = now
                // On a hot day a parked engine doesn't cool to 50 °C, so a start well below
                // running temperature still counts as cold: up to 20 °C above the outside air.
                let coldMark = values["ambient"].map { min(max(Self.coldStartMax, $0 + 20), 65) } ?? Self.coldStartMax
                coldStart = coolant < coldMark
            }
        } else if rpm < 250, driveStart != nil {
            endDrive(learn: learn)
            return [:]
        }
        guard let start = driveStart else { return [:] }
        let minutes = now.timeIntervalSince(start) / 60

        // Warm-up time on a cold start
        if coldStart && !warmRecorded {
            if coolant >= Self.warmTarget {
                warmRecorded = true
                if learn { remember(minutes, in: &warmupHistory) }
            } else if let usual = usualWarmup, minutes > max(usual * 1.5, usual + 4) {
                found["slow_warmup"] = Finding(level: .warning,
                    message: "Warming up slower than usual: \(Int(minutes)) min so far at \(Units.tempText(coolant)). This car usually warms up in about \(Int(usual.rounded())) min.",
                    advice: "A thermostat stuck open often starts like this. " + Health.coolAdvice)
            }
        }

        // Usual running temperature, once warm and moving
        if coolant >= Self.warmTarget, speed >= 30, minutes >= 8 {
            warmSamples.append((now, coolant))
            warmSamples.removeAll { now.timeIntervalSince($0.t) > 600 }
            driveWarm.append(coolant)
            if driveWarm.count > 20_000 { driveWarm.removeFirst(driveWarm.count - 20_000) }
            // Keep this drive's usual temperature as it goes, so it isn't lost if the drive
            // ends without the app seeing the engine stop.
            if learn, driveWarm.count >= 60, driveWarm.count % 60 == 0 {
                UserDefaults.standard.set(median(driveWarm), forKey: Key.pending + VehicleStore.shared.learningKey)
            }
            let recent = warmSamples.filter { now.timeIntervalSince($0.t) <= 180 }.map(\.v)
            if recent.count >= 20, let usual = usualRunning {
                let avg = recent.reduce(0, +) / Double(recent.count)
                if avg >= usual + 6 && avg < warnAt {
                    found["running_hot"] = Finding(level: .warning,
                        message: "Running hotter than usual: \(Units.tempText(avg)) for 3 minutes. This car usually runs at about \(Units.tempText(usual)).",
                        advice: "Not at the warning level yet. Keep an eye on it, check the coolant level when the engine is cold, and turn the A/C off if it keeps rising. " + Health.coolAdvice)
                }
            }
        }
        return found
    }

    /// The engine stopped, the reader went away or the app is closing: keep this drive's
    /// usual running temperature.
    func endDrive(learn: Bool) {
        UserDefaults.standard.removeObject(forKey: Key.pending + VehicleStore.shared.learningKey)
        if learn, driveWarm.count >= 60 {
            remember(median(driveWarm), in: &runningHistory)
        }
        resetDrive()
    }

    private func remember(_ v: Double, in list: inout [Double]) {
        list.append(v)
        if list.count > 20 { list.removeFirst(list.count - 20) }
        save()
    }

    private func save() {
        let k = VehicleStore.shared.learningKey
        UserDefaults.standard.set(warmupHistory, forKey: Key.warmup + k)
        UserDefaults.standard.set(runningHistory, forKey: Key.running + k)
    }

    private func median(_ a: [Double]) -> Double {
        let s = a.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

// MARK: - Battery health at each engine start

/// One engine start, as seen through the voltage at the OBD socket.
struct BatteryStart: Codable, Identifiable {
    var id: Date { time }
    let time: Date
    let resting: Double?        // volts before the start, after the car had been parked a while
    let restedMinutes: Double?
    var charging: Double?       // highest volts in the first 3 minutes of running
}

/// Grades the battery from how it rests and how it charges at each start.
/// A battery that rests at 12.6 V is full; one that rests at 12.2 V is about half
/// charged, and one that keeps resting lower start after start is wearing out.
final class BatteryHealth: ObservableObject {
    enum Grade: String { case unknown = "Not checked yet", good = "Good", fair = "Fair", weak = "Weak" }

    private static let key = "batteryStarts"
    @Published private(set) var starts: [BatteryStart] = []

    private var lastResting: (v: Double, at: Date, since: Date)?
    private var current: BatteryStart?
    private var startedAt: Date?

    init() { reload() }

    private var storageKey: String { Self.key + VehicleStore.shared.learningKey }

    /// Each vehicle keeps its own battery history; this loads the one in use.
    func reload() {
        let d = UserDefaults.standard
        if d.data(forKey: storageKey) == nil, let old = d.data(forKey: Self.key) {
            d.set(old, forKey: storageKey)          // from before vehicles had their own
            d.removeObject(forKey: Self.key)
        }
        starts = d.data(forKey: storageKey).flatMap { try? JSONDecoder().decode([BatteryStart].self, from: $0) } ?? []
        current = nil
        startedAt = nil
        lastResting = nil
    }

    /// While parked: each light voltage check.
    func noteResting(_ v: Double, parkedSince: Date) {
        lastResting = (v, Date(), parkedSince)
    }

    /// The engine just started (the app saw the voltage jump after a pause).
    func engineStarted(learn: Bool) {
        guard learn else { lastResting = nil; return }
        let rest = lastResting.flatMap { Date().timeIntervalSince($0.at) < 120 ? $0 : nil }
        current = BatteryStart(time: Date(), resting: rest?.v,
                               restedMinutes: rest.map { $0.at.timeIntervalSince($0.since) / 60 }, charging: nil)
        startedAt = Date()
        lastResting = nil
    }

    /// Every round while running.
    func observe(volts: Double?) {
        guard var c = current, let t = startedAt else { return }
        if let v = volts { c.charging = max(c.charging ?? 0, v) }
        current = c
        if Date().timeIntervalSince(t) >= 180 {
            starts.append(c)
            if starts.count > 40 { starts.removeFirst(starts.count - 40) }
            if let data = try? JSONEncoder().encode(starts) { UserDefaults.standard.set(data, forKey: storageKey) }
            current = nil
            startedAt = nil
        }
    }

    func forget() {
        starts = []
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    /// Resting readings after at least 30 minutes parked; shorter rests read high.
    private var restings: [Double] {
        starts.compactMap { s -> Double? in
            guard let v = s.resting, (s.restedMinutes ?? 0) >= 30 else { return nil }
            return v
        }
    }

    var latestResting: Double? { restings.last }
    var latestCharging: Double? { starts.last?.charging }

    /// Change in the usual resting voltage between the oldest and newest five starts.
    var trend: Double? {
        let r = restings
        guard r.count >= 10 else { return nil }
        let old = r.prefix(5).reduce(0, +) / 5
        let new = r.suffix(5).reduce(0, +) / 5
        return new - old
    }

    var grade: Grade {
        let recent = Array(restings.suffix(3))
        guard !recent.isEmpty else { return .unknown }
        let avg = recent.reduce(0, +) / Double(recent.count)
        // Cold batteries read a little lower, so allow a bit more in cold countries.
        let allow = RegionStore.shared.climate == .cold ? 0.05 : 0
        if avg < 12.2 - allow || (trend ?? 0) <= -0.3 { return .weak }
        if avg < 12.45 - allow || (trend ?? 0) <= -0.15 { return .fair }
        return .good
    }

    var summary: String {
        switch grade {
        case .unknown:
            return "The app checks the battery each time the engine starts after the car has been parked for 30 minutes or more."
        case .good:
            return "It holds its charge well while parked."
        case .fair:
            return "It isn't fully charged after parking. A long drive helps; if it stays like this, have it tested."
        case .weak:
            return "It's losing charge while parked or getting weaker. Have it tested before it fails to start the car."
        }
    }

    /// Climate note for the battery card.
    var climateNote: String? {
        switch RegionStore.shared.climate {
        case .hot: return "Heat wears batteries out faster: in hot countries they often last 2 to 3 years."
        case .cold: return "Cold weather makes a weak battery fail first, so test it before winter."
        case .temperate: return nil
        }
    }

    /// A warning to raise once when the grade turns weak.
    func finding() -> Finding? {
        guard grade == .weak, let v = latestResting else { return nil }
        return Finding(level: .warning,
                       message: String(format: "Battery getting weak: it rests at %.2f V after parking (a healthy one rests at about 12.6 V).", v),
                       advice: "Have the battery tested at a garage or battery shop. " + (climateNote ?? ""))
    }
}
