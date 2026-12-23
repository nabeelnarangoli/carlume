import Foundation
import CoreLocation
import CoreMotion
import UserNotifications

// MARK: - Rules a fleet manager sets for drivers

/// Saved on a driver's phone when it reports for a fleet vehicle. Nil values mean "no fleet rule".
struct FleetRules: Codable {
    var speedLimit: Double?          // km/h
    var workStartMin: Int?           // minutes after midnight, phone's own time
    var workEndMin: Int?
    var areaLat: Double?
    var areaLon: Double?
    var areaRadiusKm: Double?
    var dailyLimitMin: Int?          // this driver's own limit, or the fleet's

    private static let key = "fleetRules"

    static var current: FleetRules? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(FleetRules.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    var hasHours: Bool { workStartMin != nil && workEndMin != nil }
    var hasArea: Bool { areaLat != nil && areaLon != nil && (areaRadiusKm ?? 0) > 0 }

    static func timeText(_ minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        let date = Calendar.current.date(from: c) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - The limits in force, from Settings and the fleet's rules

enum DriveLimits {
    private static var d: UserDefaults { .standard }

    private static func number(_ key: String, _ fallback: Double) -> Double {
        let v = d.double(forKey: key)
        return v > 0 ? v : fallback
    }

    /// The lower of your own limit and the fleet's, in km/h.
    static var speedLimit: Double {
        let own = number(AppSettings.speedLimit, 120)
        if let fleet = FleetRules.current?.speedLimit { return min(own, fleet) }
        return own
    }

    /// True when the fleet's speed limit is the one in force.
    static var fleetSpeedLimitApplies: Bool {
        guard let fleet = FleetRules.current?.speedLimit else { return false }
        return fleet < number(AppSettings.speedLimit, 120)
    }

    static var revLimit: Double { number(AppSettings.revLimit, 4500) }

    /// Daily driving limit in minutes, or nil when it's off. A fleet's limit always applies.
    static var dailyLimitMinutes: Double? {
        if let fleet = FleetRules.current?.dailyLimitMin { return Double(fleet) }
        guard d.bool(forKey: AppSettings.dailyLimitOn) else { return nil }
        return number(AppSettings.dailyLimitHours, 9) * 60
    }

    static var dailyLimitFromFleet: Bool { FleetRules.current?.dailyLimitMin != nil }

    static func hoursText(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

// MARK: - Where the car is (the phone's GPS)

/// The phone's location while driving, for the crash alert, petrol stations nearby and the
/// fleet's area. It stays on the phone: it's only sent in a crash alert to your family contacts.
final class LocationWatch: NSObject, CLLocationManagerDelegate {
    static let shared = LocationWatch()
    private let manager = CLLocationManager()
    private(set) var last: CLLocation?
    private var running = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 50
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = true
    }

    var authorized: Bool {
        [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    /// Recent enough to send in an alert: from the last 10 minutes.
    var recent: CLLocation? {
        guard let l = last, Date().timeIntervalSince(l.timestamp) < 600 else { return nil }
        return l
    }

    func mapsLink(_ l: CLLocation) -> String {
        String(format: "https://maps.apple.com/?ll=%.6f,%.6f&q=Car", l.coordinate.latitude, l.coordinate.longitude)
    }

    /// Follows the car while the engine runs and stops when it stops, to save the phone's battery.
    func setDriving(_ driving: Bool) {
        if driving == running { return }
        running = driving
        if driving {
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
            guard authorized else { return }
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    /// One reading now, for a manager choosing the fleet's area.
    func requestOnce() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if running && authorized {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 500 { last = l }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

// MARK: - Sharp corners (the phone's motion sensor)

/// How hard the car turns, from the phone's turning rate and the car's speed: sideways force
/// = speed × turning rate. That works whichever way the phone lies, as long as it isn't being
/// handled. Only runs while driving.
final class CorneringWatch {
    static let shared = CorneringWatch()
    private let motion = CMMotionManager()
    private var running = false
    private var overSince: Date?
    private var inTurn = false
    /// Latest speed from the car, km/h.
    var speedKmh: Double = 0
    /// Called once per sharp corner, with the sideways force in g.
    var onSharpTurn: ((Double) -> Void)?

    func setDriving(_ driving: Bool) {
        guard motion.isDeviceMotionAvailable, driving != running else { return }
        running = driving
        if driving {
            motion.deviceMotionUpdateInterval = 0.1
            motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
                if let m { self?.handle(m) }
            }
        } else {
            motion.stopDeviceMotionUpdates()
            overSince = nil
            inTurn = false
        }
    }

    private func handle(_ m: CMDeviceMotion) {
        guard UserDefaults.standard.bool(forKey: AppSettings.corneringAlerts), speedKmh >= 20 else {
            overSince = nil; inTurn = false; return
        }
        // Turning rate around the up-down axis (gravity), so it doesn't matter how the phone lies.
        let g = m.gravity, r = m.rotationRate
        let gLen = max(sqrt(g.x * g.x + g.y * g.y + g.z * g.z), 0.01)
        let yaw = abs((r.x * g.x + r.y * g.y + r.z * g.z) / gLen)          // rad/s
        // Handling the phone makes it spin fast; a car turns at well under 1.5 rad/s.
        guard yaw < 1.5 else { overSince = nil; return }
        let sideways = (speedKmh / 3.6) * yaw / 9.81                         // in g
        let limit = max(UserDefaults.standard.double(forKey: AppSettings.corneringG), 0.2)
        let now = Date()
        if sideways > limit {
            if overSince == nil { overSince = now }
            // Held for most of a second, so a bump or a quick wobble doesn't count.
            if !inTurn, let s = overSince, now.timeIntervalSince(s) >= 0.7 {
                inTurn = true
                onSharpTurn?(sideways)
            }
        } else if sideways < limit * 0.7 {
            overSince = nil
            inTurn = false
        }
    }
}

// MARK: - Warnings that last while something goes on

/// Speeding, idling, long drives, the daily driving limit, low fuel, and driving outside
/// the fleet's hours or area. Each returns a warning while it lasts.
final class DrivingWatch {
    private var overSince: Date?
    private var underSince: Date?
    private var speeding = false
    private var idleSince: Date?
    private var drivingSince: Date?
    private var lastMoving: Date?
    private var lastTick: Date?

    private let breakMinutes = 15.0

    // Today's driving time, kept per day (and per signed-in driver) on the phone.
    private static func dayKey(_ now: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "driveTime.\(Backend.session?.userID ?? "me").\(f.string(from: now))"
    }

    static func todayMinutes(_ now: Date = Date()) -> Double {
        UserDefaults.standard.double(forKey: dayKey(now)) / 60
    }

    func update(_ n: [String: Double], now: Date, demo: Bool) -> [String: Finding] {
        let d = UserDefaults.standard
        let rpm = n["rpm"] ?? 0
        let speed = n["speed"] ?? 0
        let running = rpm > 400
        let dt = lastTick.map { min(now.timeIntervalSince($0), 5) } ?? 0
        lastTick = now
        var found: [String: Finding] = [:]
        let inFleet = FleetSync.shared.vehicleID != nil
        let managerTold = inFleet ? " Your fleet manager can see this alert." : ""

        // Driving time today (engine running), and time since the last break.
        if running && !demo && dt > 0 { d.set(d.double(forKey: Self.dayKey(now)) + dt, forKey: Self.dayKey(now)) }
        if running && speed > 5 {
            if let last = lastMoving, now.timeIntervalSince(last) >= breakMinutes * 60 { drivingSince = nil }
            if drivingSince == nil { drivingSince = now }
            lastMoving = now
        } else if let last = lastMoving, now.timeIntervalSince(last) >= breakMinutes * 60 {
            drivingSince = nil
        }

        // Speeding: over the limit for 3 seconds; ends after 5 seconds a little under it.
        let limit = DriveLimits.speedLimit
        if d.bool(forKey: AppSettings.speedAlerts) || DriveLimits.fleetSpeedLimitApplies {
            if speed > limit {
                underSince = nil
                if overSince == nil { overSince = now }
                if let s = overSince, now.timeIntervalSince(s) >= 3 { speeding = true }
            } else {
                overSince = nil
                if speed < limit - 2 {
                    if underSince == nil { underSince = now }
                    if let u = underSince, now.timeIntervalSince(u) >= 5 { speeding = false }
                }
            }
            if speeding {
                let shown = Units.shown(speed, unit: "km/h"), lim = Units.shown(limit, unit: "km/h")
                let way = speed > limit + 20
                found["speeding"] = Finding(level: way ? .danger : .warning,
                    message: "Speeding: \(Int(shown.value.rounded())) \(shown.unit), limit \(Int(lim.value.rounded())) \(lim.unit)",
                    advice: "Slow down to the limit." + (DriveLimits.fleetSpeedLimitApplies ? " Your fleet manager set this limit." : "") + managerTold)
            }
        } else {
            speeding = false
        }

        // Idling: engine on and standing still.
        if running && speed < 2 {
            if idleSince == nil { idleSince = now }
        } else if speed > 5 || !running {
            idleSince = nil
        }
        let idleLimit = max(d.double(forKey: AppSettings.idleMinutes), 1)
        if d.bool(forKey: AppSettings.idleAlerts), let s = idleSince, now.timeIntervalSince(s) >= idleLimit * 60 {
            found["idling"] = Finding(level: .warning,
                message: "Engine idling for \(Int(now.timeIntervalSince(s) / 60)) min",
                advice: "Switch the engine off when parked. Idling with the AC on burns fuel for nothing.")
        }

        // Long drive without a break.
        let fatigueAt = max(d.double(forKey: AppSettings.fatigueMinutes), 30)
        if d.bool(forKey: AppSettings.fatigueAlerts), let s = drivingSince, now.timeIntervalSince(s) >= fatigueAt * 60 {
            found["fatigue"] = Finding(level: .warning,
                message: "\(DriveLimits.hoursText(now.timeIntervalSince(s) / 60)) of driving without a break",
                advice: "Stop somewhere safe for at least 15 minutes. Tiredness slows your reactions as much as alcohol does.")
        }

        // Daily driving limit: a heads-up 30 minutes before, then urgent.
        if let limitMin = DriveLimits.dailyLimitMinutes {
            let today = Self.todayMinutes(now)
            let whose = DriveLimits.dailyLimitFromFleet ? "your fleet's daily limit" : "your daily limit"
            if today >= limitMin && running {
                found["daily_over"] = Finding(level: .danger,
                    message: "Daily driving limit passed: \(DriveLimits.hoursText(today)) today",
                    advice: "That's over \(whose) of \(DriveLimits.hoursText(limitMin)). Stop driving for today when it's safe." + managerTold)
            } else if today >= limitMin - 30 && running {
                found["daily_soon"] = Finding(level: .warning,
                    message: "Daily driving limit in \(Int((limitMin - today).rounded())) min",
                    advice: "You've driven \(DriveLimits.hoursText(today)) today, and \(whose) is \(DriveLimits.hoursText(limitMin)). Plan where to stop.")
            }
        }

        // Low fuel.
        if d.bool(forKey: AppSettings.lowFuelAlerts), let f = n["fuel_level"] {
            let at = max(d.double(forKey: AppSettings.lowFuelPercent), 5)
            if f < at {
                found["low_fuel"] = Finding(level: f < at / 2 ? .danger : .warning,
                    message: "Fuel low: \(Int(f.rounded()))% left",
                    advice: "Fill up soon. Tap Find petrol stations to see the nearest ones.")
            }
        }

        // The fleet's working hours and area (fleet vehicles only).
        if let rules = FleetRules.current, inFleet, running {
            if rules.hasHours, let start = rules.workStartMin, let end = rules.workEndMin {
                let c = Calendar.current.dateComponents([.hour, .minute], from: now)
                let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                let inside = start <= end ? (m >= start && m < end) : (m >= start || m < end)
                if !inside {
                    found["after_hours"] = Finding(level: .warning,
                        message: "Driving outside working hours",
                        advice: "Working hours are \(FleetRules.timeText(start)) to \(FleetRules.timeText(end))." + managerTold)
                }
            }
            if rules.hasArea, let lat = rules.areaLat, let lon = rules.areaLon, let r = rules.areaRadiusKm,
               let here = LocationWatch.shared.recent {
                let km = here.distance(from: CLLocation(latitude: lat, longitude: lon)) / 1000
                if km > r {
                    found["outside_area"] = Finding(level: .warning,
                        message: "Outside the fleet's area: \(Units.distText(km)) from its centre",
                        advice: "The area is \(Units.distText(r)) around the centre your fleet manager chose." + managerTold)
                }
            }
        }
        return found
    }
}

// MARK: - Weekly report card

struct WeeklyReport {
    /// One drive, from this phone's own trips or from the fleet's server.
    struct Entry {
        var km: Double
        var minutes: Double
        var score: Int
        var harshAccel: Int
        var harshBrake: Int
        var speedingSeconds: Double
        var overRevs: Int
        var sharpTurns: Int
        var idleSeconds: Double
        var litres: Double?
        var cost: Double?
        var currency: String?
    }

    let trips: Int
    let km: Double
    let minutes: Double
    let score: Int?
    let harshAccel: Int
    let harshBrake: Int
    let speedingMinutes: Double
    let overRevs: Int
    let sharpTurns: Int
    let idlePercent: Double
    let litres: Double?
    let cost: Double?
    let currency: String?

    init(entries list: [Entry]) {
        trips = list.count
        km = list.reduce(0) { $0 + $1.km }
        minutes = list.reduce(0) { $0 + $1.minutes }
        // Longer drives count for more in the average.
        let weight = list.reduce(0.0) { $0 + max($1.km, 0.1) }
        score = list.isEmpty ? nil : Int((list.reduce(0.0) { $0 + Double($1.score) * max($1.km, 0.1) } / weight).rounded())
        harshAccel = list.reduce(0) { $0 + $1.harshAccel }
        harshBrake = list.reduce(0) { $0 + $1.harshBrake }
        speedingMinutes = list.reduce(0) { $0 + $1.speedingSeconds } / 60
        overRevs = list.reduce(0) { $0 + $1.overRevs }
        sharpTurns = list.reduce(0) { $0 + $1.sharpTurns }
        let idle = list.reduce(0) { $0 + $1.idleSeconds }
        idlePercent = minutes > 0 ? idle / (minutes * 60) * 100 : 0
        let l = list.compactMap(\.litres)
        litres = l.isEmpty ? nil : l.reduce(0, +)
        let c = list.compactMap(\.cost)
        cost = c.isEmpty ? nil : c.reduce(0, +)
        currency = list.last?.currency
    }

    init(_ list: [Trip]) {
        self.init(entries: list.map {
            Entry(km: $0.km, minutes: $0.minutes, score: $0.score, harshAccel: $0.harshAccel, harshBrake: $0.harshBrake,
                  speedingSeconds: $0.speedingSeconds ?? 0, overRevs: $0.overRevs ?? 0, sharpTurns: $0.sharpTurns ?? 0,
                  idleSeconds: $0.idleSeconds, litres: $0.litres, cost: $0.cost, currency: $0.currency)
        })
    }

    init(rows: [TripRowData]) {
        self.init(entries: rows.map {
            Entry(km: $0.km, minutes: $0.minutes, score: $0.score, harshAccel: $0.harsh_accel, harshBrake: $0.harsh_brake,
                  speedingSeconds: $0.speeding_s ?? 0, overRevs: $0.over_revs ?? 0, sharpTurns: $0.sharp_turns ?? 0,
                  idleSeconds: $0.idle_pct / 100 * $0.minutes * 60, litres: $0.litres, cost: $0.cost, currency: $0.currency)
        })
    }

    static func lastWeek(_ all: [Trip], now: Date = Date()) -> WeeklyReport {
        WeeklyReport(all.filter { now.timeIntervalSince($0.start) < 7 * 86400 })
    }

    var summary: String {
        var parts = ["\(trips) trip\(trips == 1 ? "" : "s"), \(Units.distText(km))"]
        if let score { parts.append("score \(score)") }
        parts.append("\(harshAccel + harshBrake) harsh starts or stops")
        if speedingMinutes >= 1 { parts.append("\(Int(speedingMinutes.rounded())) min speeding") }
        if let cost, let currency { parts.append("fuel \(Money.amount(cost, currency))") }
        return parts.joined(separator: ", ")
    }

    private static let reminderID = "carlume.weekly"

    /// A notification on Sunday at 6 PM with the week's summary, refreshed after every trip.
    static func scheduleReminder(trips all: [Trip]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
        guard UserDefaults.standard.bool(forKey: AppSettings.weeklyReport) else { return }
        var c = DateComponents()
        c.weekday = 1
        c.hour = 18
        guard let next = Calendar.current.nextDate(after: Date(), matching: c, matchingPolicy: .nextTime) else { return }
        // The week that ends at that Sunday, as far as it's been driven so far.
        let report = WeeklyReport(all.filter { next.timeIntervalSince($0.start) < 7 * 86400 })
        guard report.trips > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Your weekly driving report"
        content.body = report.summary.prefix(1).uppercased() + report.summary.dropFirst() + "."
        content.sound = .default
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: next)
        center.add(UNNotificationRequest(identifier: reminderID, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }

    private static let fleetReminderID = "carlume.weekly.fleet"

    /// For a fleet manager: a reminder every Sunday at 6 PM that the fleet's report card is ready.
    static func scheduleFleetReminder(fleetName: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [fleetReminderID])
        guard UserDefaults.standard.bool(forKey: AppSettings.weeklyReport) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Weekly report card: \(fleetName)"
        content.body = "Each driver's score, harsh starts and stops, speeding and fuel cost for the week. Open Manage > Weekly report card."
        content.sound = .default
        var c = DateComponents()
        c.weekday = 1
        c.hour = 18
        center.add(UNNotificationRequest(identifier: fleetReminderID, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: true)))
    }
}
