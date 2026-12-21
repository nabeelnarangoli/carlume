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
    private static let key = "trips"
    static let priceKey = "fuelPricePerLitre"      // in the local currency

    @Published private(set) var trips: [Trip] = []
    @Published private(set) var current: Trip?

    private var lastTime: Date?
    private var lastSpeed: Double?
    private var stoppedSince: Date?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let list = try? JSONDecoder().decode([Trip].self, from: data) {
            trips = list
        }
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
            // Fuel: the car's own fuel rate if it reports one, else from the air flow.
            if let rate = fresh("fuel_rate") {
                t.litres = (t.litres ?? 0) + rate * dt / 3600
            } else if let maf = fresh("maf") {
                let diesel = values["fuel_type"]?.value == 4
                let litresPerSecond = maf / (diesel ? 14.5 : 14.7) / (diesel ? 832 : 745)
                t.litres = (t.litres ?? 0) + litresPerSecond * dt
            }
            // Hard acceleration or braking: more than about 3 m/s² (11 km/h every second).
            if let ls = lastSpeed, dt >= 0.4, dt <= 3 {
                let rate = (speed - ls) / dt          // km/h per second
                if rate > 11 { t.harshAccel += 1 }
                if rate < -13 { t.harshBrake += 1 }
            }
        }
        lastTime = now
        lastSpeed = speed
        t.end = now
        current = t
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
