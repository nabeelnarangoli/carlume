import Foundation
import SwiftUI

// MARK: - Rows on the server

struct Profile: Codable {
    let id: String
    var full_name: String
    var role: String
}

struct Fleet: Codable, Identifiable {
    let id: String
    var name: String
    var country: String
    var plan: String?
    var vehicle_limit: Int?
    // Rules for the fleet's drivers, set by the manager. Nil = no rule.
    var speed_limit_kmh: Int?
    var work_start_min: Int?
    var work_end_min: Int?
    var area_lat: Double?
    var area_lon: Double?
    var area_radius_km: Double?
    var daily_limit_min: Int?
}

struct Membership: Codable {
    let fleet_id: String
    let user_id: String
    let role: String
}

struct FleetVehicle: Codable, Identifiable, Hashable {
    let id: String
    let fleet_id: String
    var name: String
    var plate: String
    var make: String
    var model: String
    var year: String
    var vin: String
    var join_code: String?
    var driver_id: String?
}

struct CodeSummary: Codable, Hashable {
    let code: String
    let kind: String
    let text: String
    let verdict: String
}

struct VehicleStatus: Codable {
    var vehicle_id: String
    var driver_id: String?
    var updated_at: Date
    var connected: Bool
    var engine_running: Bool
    var status: String                 // ok, warning, urgent
    var battery_v: Double?
    var fuel_pct: Double?
    var odometer_km: Double?
    var coolant_c: Double?
    var speed_kmh: Double?
    var mil_on: Bool?
    var codes: [CodeSummary]
    var next_service: String?
    var service_state: String?
    var battery_grade: String?
    var last_trip: TripSummary?
    /// Everything the driver's screens show. Only loaded for the manager's live view.
    var live: LiveSnapshot?

    /// The columns for lists, without the big `live` part.
    static let listColumns = "vehicle_id,driver_id,updated_at,connected,engine_running,status,battery_v,fuel_pct,odometer_km,coolant_c,speed_kmh,mil_on,codes,next_service,service_state,battery_grade,last_trip"

    var color: Color { status == "urgent" ? .red : (status == "warning" ? .orange : .green) }
    var stale: Bool { Date().timeIntervalSince(updated_at) > 15 * 60 }
}

struct TripSummary: Codable, Hashable {
    let started_at: Date
    let km: Double
    let minutes: Double
    let score: Int
    let cost: Double?
    let currency: String?
}

struct TripRowData: Codable, Identifiable {
    let id: String
    let vehicle_id: String
    let driver_id: String?
    let started_at: Date
    let ended_at: Date
    let km: Double
    let minutes: Double
    let score: Int
    let idle_pct: Double
    let harsh_accel: Int
    let harsh_brake: Int
    let litres: Double?
    let cost: Double?
    let currency: String?
    var speeding_s: Double?
    var over_revs: Int?
    var sharp_turns: Int?
}

struct FleetAlert: Codable, Identifiable {
    let id: String
    let vehicle_id: String
    let created_at: Date
    let level: String
    let message: String
    let advice: String

    var color: Color { level == "danger" ? .red : (level == "warning" ? .orange : .blue) }
}

// MARK: - Who is signed in, and as what

/// Where the app starts: signed out, a driver, a manager, or used without an account.
final class Account: ObservableObject {
    static let shared = Account()

    enum Mode: Equatable { case signedOut, driver, manager, solo }

    private static let soloKey = "account.solo"
    private static let modeKey = "account.mode"          // a manager can switch this phone to driver mode
    private static let pendingFleetKey = "account.pendingFleet"

    @Published var mode: Mode = .signedOut {
        // Guests and each account see only their own vehicles and trips.
        didSet {
            switch mode {
            case .signedOut, .solo:
                DataScope.activate(DataScope.guest)
            case .driver, .manager:
                if let id = Backend.session?.userID { DataScope.activate("user." + id) }
            }
        }
    }
    @Published var profile: Profile?
    @Published var fleets: [Fleet] = []
    @Published var myVehicle: FleetVehicle?            // the vehicle this phone drives, if any
    @Published var busy = false
    @Published var message: String?

    var email: String { Backend.shownLogin(Backend.session?.email ?? "") }
    var isManager: Bool { profile?.role == "manager" }

    init() {
        if UserDefaults.standard.bool(forKey: Self.soloKey) {
            mode = .solo
        } else if Backend.session != nil {
            mode = .driver
            Task { await self.refresh() }
        }
    }

    /// Only the fleets this person manages (an admin can read every fleet, but the app shows their own).
    private static func myFleetsPath(_ uid: String) -> String {
        "fleets?select=id,name,country,plan,vehicle_limit,speed_limit_kmh,work_start_min,work_end_min,area_lat,area_lon,area_radius_km,daily_limit_min,fleet_members!inner(user_id,role)"
            + "&fleet_members.user_id=eq.\(uid)&fleet_members.role=eq.manager&order=created_at"
    }

    @MainActor
    func useWithoutAccount() {
        UserDefaults.standard.set(true, forKey: Self.soloKey)
        mode = .solo
    }

    @MainActor
    func backToSignIn() {
        UserDefaults.standard.set(false, forKey: Self.soloKey)
        mode = .signedOut
    }

    @MainActor
    func signIn(email: String, password: String) async {
        await run {
            try await Backend.signIn(email: email, password: password)
            UserDefaults.standard.set(false, forKey: Self.soloKey)
            await self.refresh()
        }
    }

    @MainActor
    func signUp(email: String, password: String, name: String, manager: Bool, fleetName: String) async {
        await run {
            let signedIn = try await Backend.signUp(email: email, password: password, name: name,
                                                     role: manager ? "manager" : "driver",
                                                     fleetName: manager ? (fleetName.isEmpty ? "\(name)'s fleet" : fleetName) : "")
            guard signedIn else {
                // Remember the fleet name so the fleet is made at the first sign-in after confirming.
                if manager { UserDefaults.standard.set(fleetName.isEmpty ? "\(name)'s fleet" : fleetName, forKey: Self.pendingFleetKey) }
                self.message = "Check your email and tap the link to confirm your account, then sign in here."
                return
            }
            if manager {
                try await Backend.rpc("create_fleet", ["fleet_name": fleetName.isEmpty ? "\(name)'s fleet" : fleetName,
                                                       "fleet_country": RegionStore.shared.countryCode])
            }
            UserDefaults.standard.set(false, forKey: Self.soloKey)
            await self.refresh()
        }
    }

    @MainActor
    func resetPassword(email: String) async {
        await run {
            try await Backend.resetPassword(email: email)
            self.message = "If that email has an account, a link to set a new password is on its way."
        }
    }

    @MainActor
    func signOut() {
        Backend.signOut()
        profile = nil
        fleets = []
        myVehicle = nil
        FleetSync.shared.detach()
        FleetRules.clear()
        UserDefaults.standard.removeObject(forKey: Self.modeKey)
        mode = .signedOut
    }

    /// Loads the profile, fleets and the vehicle this phone drives, and picks the start screen.
    @MainActor
    func refresh() async {
        guard let uid = Backend.session?.userID else { mode = .signedOut; return }
        do {
            profile = try await Backend.select("profiles?select=id,full_name,role&id=eq.\(uid)", as: Profile.self).first
            fleets = try await Backend.select(Self.myFleetsPath(uid), as: Fleet.self)
            if isManager, fleets.isEmpty, let pending = UserDefaults.standard.string(forKey: Self.pendingFleetKey) {
                UserDefaults.standard.removeObject(forKey: Self.pendingFleetKey)
                _ = try? await Backend.rpc("create_fleet", ["fleet_name": pending, "fleet_country": RegionStore.shared.countryCode])
                fleets = try await Backend.select(Self.myFleetsPath(uid), as: Fleet.self)
            }
            myVehicle = try await Backend.select("vehicles?select=*&driver_id=eq.\(uid)", as: FleetVehicle.self).first
            let wantsDriver = UserDefaults.standard.string(forKey: Self.modeKey) == "driver"
            mode = (isManager && !wantsDriver) ? .manager : .driver
            if let v = myVehicle {
                FleetSync.shared.attach(vehicleID: v.id)
                await ShiftStore.shared.loadFleetList(fleetID: v.fleet_id)
                await loadRules(fleetID: v.fleet_id, uid: uid)
            } else {
                FleetSync.shared.detach()
                FleetRules.clear()
            }
        } catch {
            message = error.localizedDescription
            if Backend.session == nil { mode = .signedOut }
        }
    }

    /// The fleet's rules for this driver: speed limit, working hours, area and daily driving limit.
    @MainActor
    private func loadRules(fleetID: String, uid: String) async {
        struct MemberLimit: Decodable { let daily_limit_min: Int? }
        let fleet = try? await Backend.select("fleets?select=id,name,country,speed_limit_kmh,work_start_min,work_end_min,area_lat,area_lon,area_radius_km,daily_limit_min&id=eq.\(fleetID)",
                                              as: Fleet.self).first
        let mine = try? await Backend.select("fleet_members?select=daily_limit_min&fleet_id=eq.\(fleetID)&user_id=eq.\(uid)",
                                             as: MemberLimit.self).first
        guard let fleet else { return }       // keep the last rules if the server can't be reached
        FleetRules(speedLimit: fleet.speed_limit_kmh.map(Double.init),
                   workStartMin: fleet.work_start_min, workEndMin: fleet.work_end_min,
                   areaLat: fleet.area_lat, areaLon: fleet.area_lon, areaRadiusKm: fleet.area_radius_km,
                   dailyLimitMin: mine?.daily_limit_min ?? fleet.daily_limit_min).save()
    }

    /// A manager can use this phone in a vehicle too, and switch back.
    @MainActor
    func switchToDriver() {
        UserDefaults.standard.set("driver", forKey: Self.modeKey)
        mode = .driver
    }

    @MainActor
    func switchToManager() {
        UserDefaults.standard.removeObject(forKey: Self.modeKey)
        mode = .manager
    }

    @MainActor
    func joinVehicle(code: String) async {
        await run {
            try await Backend.rpc("join_vehicle", ["code": code])
            await self.refresh()
            if let v = self.myVehicle {
                self.message = "This phone now reports for \(v.name)."
                // Show the fleet vehicle's name on the Live tab, unless the driver already named it.
                if !VehicleStore.shared.profile.created || VehicleStore.shared.profile.name.isEmpty {
                    VehicleStore.shared.profile.name = v.name
                    if !v.make.isEmpty { VehicleStore.shared.profile.make = v.make }
                    if !v.model.isEmpty { VehicleStore.shared.profile.model = v.model }
                    if !v.year.isEmpty { VehicleStore.shared.profile.year = v.year }
                    VehicleStore.shared.profile.created = true
                }
            }
        }
    }

    @MainActor
    func leaveVehicle() async {
        await run {
            try await Backend.rpc("leave_vehicle")
            FleetSync.shared.detach()
            await self.refresh()
        }
    }

    @MainActor
    func createFleet(name: String) async {
        await run {
            try await Backend.rpc("create_fleet", ["fleet_name": name, "fleet_country": RegionStore.shared.countryCode])
            try await Backend.update("profiles?id=eq.\(Backend.session?.userID ?? "")", ["role": "manager"])
            UserDefaults.standard.removeObject(forKey: Self.modeKey)
            await self.refresh()
        }
    }

    @MainActor
    private func run(_ work: @escaping @MainActor () async throws -> Void) async {
        busy = true
        message = nil
        do { try await work() } catch { message = error.localizedDescription }
        busy = false
    }
}

// MARK: - Sending this car's status up (driver phones)

/// While the phone drives a fleet vehicle, it sends a short status about once a minute,
/// each new alert straight away, and each finished trip. Never the one-second data.
final class FleetSync {
    static let shared = FleetSync()
    private(set) var vehicleID: String?
    private var lastSent = Date.distantPast
    private var lastTripSent: UUID?
    private var sending = false

    func attach(vehicleID: String) { self.vehicleID = vehicleID }
    func detach() { vehicleID = nil }

    /// Called after every reading round.
    func tick(engine: MonitorEngine) {
        guard vehicleID != nil, !engine.demoMode else { return }
        ShiftStore.shared.remindIfNeeded(engineRunning: (engine.values["rpm"]?.value ?? 0) > 400 && !engine.enginePaused)
        // Every 10 seconds while driving, so the manager's live view keeps up; once a minute otherwise.
        let running = (engine.values["rpm"]?.value ?? 0) > 400 && !engine.enginePaused
        if Date().timeIntervalSince(lastSent) >= (running ? 10 : 60) { sendStatus(engine: engine) }
        if let t = engine.trips.trips.last, t.id != lastTripSent, Date().timeIntervalSince(t.end) < 3600 {
            lastTripSent = t.id
            sendTrip(t)
        }
    }

    func sendStatus(engine: MonitorEngine) {
        guard let vid = vehicleID, !sending, let uid = Backend.session?.userID else { return }
        lastSent = Date()
        let v = engine.values
        let p = VehicleStore.shared.profile
        let s = p.service
        let urgent = engine.active.values.contains { $0.level == .danger }
            || Diagnosis.overall(engine.codes).map { $0 >= .bookToday } == true
        let warning = engine.active.values.contains { $0.level == .warning } || !engine.codes.isEmpty || engine.milOn == true
        let last = engine.trips.trips.last.map {
            TripSummary(started_at: $0.start, km: $0.km, minutes: $0.minutes, score: $0.score, cost: $0.cost, currency: $0.currency)
        }
        let row = VehicleStatus(
            vehicle_id: vid, driver_id: uid, updated_at: Date(),
            connected: engine.connected, engine_running: (v["rpm"]?.value ?? 0) > 400 && !engine.enginePaused,
            status: urgent ? "urgent" : (warning ? "warning" : "ok"),
            battery_v: v["battery_v"]?.value ?? v["module_voltage"]?.value, fuel_pct: v["fuel_level"]?.value,
            odometer_km: p.odometerKm, coolant_c: v["coolant"]?.value, speed_kmh: v["speed"]?.value,
            mil_on: engine.milOn,
            codes: engine.codes.map { CodeSummary(code: $0.code, kind: $0.kind, text: $0.text,
                                                  verdict: Diagnosis.verdict(for: $0).title) },
            next_service: s.state == .unknown ? nil : s.short,
            service_state: s.state == .unknown ? nil : "\(s.state)",
            battery_grade: engine.battery.grade == .unknown ? nil : engine.battery.grade.rawValue,
            last_trip: last,
            live: LiveSnapshot(engine: engine))
        sending = true
        Task {
            defer { self.sending = false }
            try? await Backend.upsert("vehicle_status", [row], onConflict: "vehicle_id")
        }
    }

    func sendAlert(level: AlertLevel, message: String, advice: String) {
        guard let vid = vehicleID, level != .info, let uid = Backend.session?.userID else { return }
        struct Row: Encodable { let vehicle_id: String; let driver_id: String; let level: String; let message: String; let advice: String }
        let row = Row(vehicle_id: vid, driver_id: uid, level: level.rawValue, message: message, advice: advice)
        Task {
            try? await Backend.insert("alerts", [row])
            self.lastSent = .distantPast        // send the new status on the next round too
        }
    }

    private func sendTrip(_ t: Trip) {
        guard let vid = vehicleID, let uid = Backend.session?.userID else { return }
        struct Row: Encodable {
            let id: String; let vehicle_id: String; let driver_id: String; let started_at: Date; let ended_at: Date
            let km: Double; let minutes: Double; let score: Int; let idle_pct: Double; let harsh_accel: Int
            let harsh_brake: Int; let litres: Double?; let cost: Double?; let currency: String?
            let speeding_s: Double; let over_revs: Int; let sharp_turns: Int
        }
        let row = Row(id: t.id.uuidString, vehicle_id: vid, driver_id: uid, started_at: t.start, ended_at: t.end,
                      km: t.km, minutes: t.minutes, score: t.score, idle_pct: t.idlePercent, harsh_accel: t.harshAccel,
                      harsh_brake: t.harshBrake, litres: t.litres, cost: t.cost, currency: t.currency,
                      speeding_s: t.speedingSeconds ?? 0, over_revs: t.overRevs ?? 0, sharp_turns: t.sharpTurns ?? 0)
        Task { try? await Backend.upsert("trips", [row], onConflict: "id") }
    }
}
