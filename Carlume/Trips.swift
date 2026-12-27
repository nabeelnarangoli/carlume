import Foundation

/// One drive, from engine start to engine off.
struct Trip: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Date
    var end: Date
    var km: Double = 0
    var idleSeconds: Double = 0
    var harshAccel = 0
    var harshBrake = 0
    var highRevSeconds: Double = 0
    var litres: Double?               // from the fuel rate or the air flow; nil if the car reports neither
    var costPerLitre: Double?         // fuel price when the trip was saved, in the local currency
    var currency: String?
    // Added later, so older saved trips have none of these.
    var speedingSeconds: Double?      // time above the speed limit
    var overRevs: Int?                // times the engine went above the RPM limit
    var sharpTurns: Int?              // corners taken hard, from the phone's motion sensor

    var minutes: Double { end.timeIntervalSince(start) / 60 }
    var idlePercent: Double { minutes > 0 ? idleSeconds / (minutes * 60) * 100 : 0 }
    var cost: Double? {
        guard let l = litres, let p = costPerLitre else { return nil }
        return l * p
    }

    /// 100 is a smooth, efficient drive. Points come off for hard acceleration, hard
    /// braking, long idling and running the engine at high revs.
    var score: Int {
        var s = 100.0
        s -= Double(harshAccel) * 3
        s -= Double(harshBrake) * 4
        s -= max(0, idlePercent - 15) / 2
        s -= highRevSeconds / 30
        s -= Double(overRevs ?? 0) * 2
        s -= Double(sharpTurns ?? 0) * 3
        s -= (speedingSeconds ?? 0) / 30
        return Int(max(0, min(100, s)).rounded())
    }

    /// Litres per 100 km, or miles per US gallon where the region uses miles.
    var economyText: String? {
        guard let l = litres, km >= 1 else { return nil }
        if Units.miles {
            let mpg = (km / 1.609344) / (l / 3.785411784)
            return String(format: "%.1f mpg", mpg)
        }
        return String(format: "%.1f L/100 km", l / km * 100)
    }

    var fuelText: String? {
        guard let l = litres else { return nil }
        return Units.miles && RegionStore.shared.countryCode == "US"
            ? String(format: "%.2f gal", l / 3.785411784) : String(format: "%.1f L", l)
    }
}

/// Builds trips from the live readings and keeps the last 200 on the phone.
final class TripTracker: ObservableObject {
    private static let legacyKey = "trips"
    /// Each account (and the guest) keeps its own trips.
    private static var key: String { "trips." + DataScope.current }
    static let priceKey = "fuelPricePerLitre"      // in the local currency

    @Published private(set) var trips: [Trip] = []
    @Published private(set) var current: Trip?

    private var lastTime: Date?
    private var lastSpeed: Double?
    private var stoppedSince: Date?

    enum Event { case accel, brake, overRev, crash }
    /// Called once for each driving event. The value is km/h per second for accel and brake,
    /// the RPM for overRev, and the speed just before the stop for crash.
    var onEvent: ((Event, Double) -> Void)?
    private var harshSpeed: (value: Double, at: Date)?
    private var inAccel = false
    private var inBrake = false
    private var inRev = false

    /// A sharp corner, seen by the phone's motion sensor while this trip runs.
    func countSharpTurn() {
        guard current != nil else { return }
        current?.sharpTurns = (current?.sharpTurns ?? 0) + 1
    }

    init() { load() }

    private func load() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Self.key), let list = try? JSONDecoder().decode([Trip].self, from: data) {
            trips = list
        } else if DataScope.current != DataScope.guest, !d.bool(forKey: "trips.claimed"),
                  let data = d.data(forKey: Self.legacyKey), let list = try? JSONDecoder().decode([Trip].self, from: data) {
            // Trips saved before accounts had their own: they belong to the first account.
            trips = list
            d.set(true, forKey: "trips.claimed")
            save()
        } else {
            trips = []
        }
    }

    /// Someone else is using the app now (signed in, signed out or guest).
    func reloadForScope() {
        current = nil
        stoppedSince = nil
        load()
    }

    /// Fuel price per litre that the user typed in Settings > Region, or nil.
    static var fuelPrice: Double? {
        let v = UserDefaults.standard.double(forKey: priceKey)
        return v > 0 ? v : nil
    }

    func update(_ values: [String: Reading], now: Date = Date()) {
        func fresh(_ k: String) -> Double? {
            guard let r = values[k], let v = r.value, now.timeIntervalSince(r.time) < 5 else { return nil }
            return v
        }
        let rpm = fresh("rpm")
        let speed = fresh("speed") ?? 0
        let running = (rpm ?? 0) > 400

        if running {
            stoppedSince = nil
            if current == nil {
                current = Trip(start: now, end: now)
                lastTime = nil
                lastSpeed = nil
                harshSpeed = nil
                inAccel = false
                inBrake = false
                inRev = false
            }
        } else if current != nil {
            if stoppedSince == nil { stoppedSince = now }
            if let s = stoppedSince, now.timeIntervalSince(s) >= 60 { finish(at: s) }
            return
        }
        guard var t = current else { return }

        let dt = lastTime.map { min(now.timeIntervalSince($0), 5) } ?? 0
        if dt > 0 {
            t.km += speed * dt / 3600
            if speed < 3 { t.idleSeconds += dt }
            if (rpm ?? 0) > 4000 { t.highRevSeconds += dt }
            if speed > DriveLimits.speedLimit { t.speedingSeconds = (t.speedingSeconds ?? 0) + dt }
            // Fuel: the car's own fuel rate if it reports one, else from the air flow.
            if let rate = fresh("fuel_rate") {
                t.litres = (t.litres ?? 0) + rate * dt / 3600
            } else if let maf = fresh("maf") {
                let diesel = values["fuel_type"]?.value == 4
                let litresPerSecond = maf / (diesel ? 14.5 : 14.7) / (diesel ? 832 : 745)
                t.litres = (t.litres ?? 0) + litresPerSecond * dt
            }
        }
        checkHarsh(values, now: now, trip: &t)
        if let r = rpm {
            if r > DriveLimits.revLimit {
                if !inRev { inRev = true; t.overRevs = (t.overRevs ?? 0) + 1; onEvent?(.overRev, r) }
            } else if r < DriveLimits.revLimit - 300 {
                inRev = false
            }
        }
        lastTime = now
        lastSpeed = speed
        t.end = now
        current = t
    }

    /// Hard acceleration or braking, from how fast the speed changes between two speed readings
    /// (by the time each was read, so a slow reading round doesn't look like a sudden change).
    /// Each push of the pedal counts once, however many readings it lasts. Limits are in Settings;
    /// the defaults are 11 km/h in one second speeding up and 13 km/h in one second slowing down.
    private func checkHarsh(_ values: [String: Reading], now: Date, trip t: inout Trip) {
        guard let r = values["speed"], let v = r.value, now.timeIntervalSince(r.time) < 5 else { return }
        guard let prev = harshSpeed else { harshSpeed = (v, r.time); return }
        guard r.time > prev.at else { return }          // no new speed reading yet
        harshSpeed = (v, r.time)
        let dt = r.time.timeIntervalSince(prev.at)
        guard dt >= 0.4, dt <= 3 else { return }
        let rate = (v - prev.value) / dt                // km/h per second
        let d = UserDefaults.standard
        let accelAt = d.double(forKey: AppSettings.harshAccel) > 0 ? d.double(forKey: AppSettings.harshAccel) : 11
        let brakeAt = d.double(forKey: AppSettings.harshBrake) > 0 ? d.double(forKey: AppSettings.harshBrake) : 13
        if rate > accelAt {
            if !inAccel { inAccel = true; t.harshAccel += 1; onEvent?(.accel, rate) }
        } else {
            inAccel = false
        }
        if -rate > brakeAt {
            if !inBrake { inBrake = true; t.harshBrake += 1; onEvent?(.brake, -rate) }
        } else {
            inBrake = false
        }
        // A stop from 30 km/h or more to almost nothing, harder than braking alone can do
        // (about 40 km/h in one second, over 1 g), looks like a crash. The app then asks the
        // driver before telling anyone.
        if prev.value >= 30, v <= 5, -rate >= 40 { onEvent?(.crash, prev.value) }
    }

    /// The engine went off (or the app paused): save the trip if it was a real drive.
    func finish(at end: Date = Date()) {
        guard var t = current else { return }
        current = nil
        stoppedSince = nil
        t.end = end
        guard t.minutes >= 2 else { return }
        t.costPerLitre = Self.fuelPrice
        t.currency = RegionStore.shared.country.currency
        trips.append(t)
        if trips.count > 200 { trips.removeFirst(trips.count - 200) }
        save()
        WeeklyReport.scheduleReminder(trips: trips)
    }

    func forget() {
        trips = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(trips) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Trips as a spreadsheet file, for expenses or a fleet manager.
    func csv(car: VehicleProfile) -> URL? {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        var text = "# Trips for \(car.displayName). Distances in \(Units.distUnit).\n"
        text += "start,end,minutes,distance_\(Units.distUnit),score,idle_percent,hard_accelerations,hard_braking,fuel_litres,cost,currency\n"
        for t in trips {
            text += [iso.string(from: t.start), iso.string(from: t.end), String(format: "%.0f", t.minutes),
                     String(format: "%.1f", Units.dist(t.km)), "\(t.score)", String(format: "%.0f", t.idlePercent),
                     "\(t.harshAccel)", "\(t.harshBrake)", t.litres.map { String(format: "%.2f", $0) } ?? "",
                     t.cost.map { String(format: "%.2f", $0) } ?? "", t.currency ?? ""].joined(separator: ",") + "\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Carlume-trips.csv")
        do { try text.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
}
