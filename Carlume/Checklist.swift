import Foundation
import SwiftUI
import UserNotifications

// MARK: - The list a driver goes through

/// One thing to look at during the daily check.
struct CheckItem: Codable, Identifiable, Hashable {
    var id: String
    var label: String
    var hint: String
    var icon: String          // SF Symbol
    var group: String         // "Outside", "Inside", "Safety and papers", "Finishing up"
    var phase: String         // "in", "out" or "both"

    func applies(to kind: VehicleCheck.Kind) -> Bool {
        phase == "both" || (phase == "in" && kind == .checkIn) || (phase == "out" && kind == .checkOut)
    }

    /// The list used when the fleet hasn't made its own.
    static let standard: [CheckItem] = [
        // Outside
        .init(id: "tyres", label: "Tyres", hint: "No flat or low tyre, no cuts or bulges", icon: "circle.circle", group: "Outside", phase: "in"),
        .init(id: "lights", label: "Lights and indicators", hint: "Headlights, brake lights and indicators work", icon: "headlight.high.beam.fill", group: "Outside", phase: "in"),
        .init(id: "body", label: "Body and mirrors", hint: "No new dents, scratches or broken mirrors", icon: "car.side", group: "Outside", phase: "both"),
        .init(id: "glass", label: "Windscreen and wipers", hint: "No cracks, wipers clean the glass", icon: "windshield.front.and.wiper", group: "Outside", phase: "in"),
        .init(id: "leaks", label: "Nothing leaking", hint: "No puddle of oil, coolant or fuel under the car", icon: "drop.fill", group: "Outside", phase: "in"),
        // Inside
        .init(id: "warning_lights", label: "Dashboard warning lights", hint: "No warning lights stay on after starting", icon: "exclamationmark.triangle.fill", group: "Inside", phase: "in"),
        .init(id: "brakes", label: "Brakes", hint: "Pedal feels firm, handbrake holds", icon: "exclamationmark.brakesignal", group: "Inside", phase: "in"),
        .init(id: "seatbelts", label: "Seat belts", hint: "All belts lock and release", icon: "figure.seated.seatbelt", group: "Inside", phase: "in"),
        .init(id: "horn", label: "Horn", hint: "Horn sounds", icon: "speaker.wave.2.fill", group: "Inside", phase: "in"),
        .init(id: "ac", label: "Air conditioning", hint: "Blows cold air", icon: "snowflake", group: "Inside", phase: "in"),
        .init(id: "clean", label: "Clean inside", hint: "No rubbish, seats and floor clean", icon: "sparkles", group: "Inside", phase: "both"),
        // Safety and papers
        .init(id: "kit", label: "Safety kit", hint: "Fire extinguisher, first aid kit and warning triangle on board", icon: "cross.case.fill", group: "Safety and papers", phase: "in"),
        .init(id: "papers", label: "Papers", hint: "Registration card and your licence with you", icon: "doc.text.fill", group: "Safety and papers", phase: "in"),
        // Finishing up
        .init(id: "drive_problems", label: "No problems on the road", hint: "No noises, shaking or warning lights while driving", icon: "road.lanes", group: "Finishing up", phase: "out"),
        .init(id: "parked", label: "Parked safely", hint: "Parked in the right place, handbrake on", icon: "parkingsign.circle.fill", group: "Finishing up", phase: "out"),
        .init(id: "locked", label: "Lights off and locked", hint: "Lights and AC off, windows closed, car locked", icon: "lock.fill", group: "Finishing up", phase: "out"),
        .init(id: "keys", label: "Keys handed in", hint: "Keys and fuel card back where they belong", icon: "key.fill", group: "Finishing up", phase: "out"),
    ]

    static let groupIcons: [String: String] = [
        "Outside": "car.fill", "Inside": "steeringwheel", "Safety and papers": "shield.lefthalf.filled",
        "Finishing up": "flag.checkered",
    ]
}

/// How one item turned out.
enum CheckResult: String, Codable, CaseIterable {
    case ok, issue, na

    var title: String {
        switch self {
        case .ok: return "OK"
        case .issue: return "Problem"
        case .na: return "N/A"
        }
    }
    var icon: String {
        switch self {
        case .ok: return "checkmark"
        case .issue: return "exclamationmark"
        case .na: return "minus"
        }
    }
    var color: Color {
        switch self {
        case .ok: return .green
        case .issue: return .orange
        case .na: return .gray
        }
    }
}

struct CheckAnswer: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var icon: String
    var result: CheckResult
    var note: String
}

/// One finished check-in or check-out.
struct VehicleCheck: Codable, Identifiable {
    enum Kind: String, Codable {
        case checkIn = "check_in", checkOut = "check_out"
        var title: String { self == .checkIn ? "Check-in" : "Check-out" }
        var icon: String { self == .checkIn ? "sun.max.fill" : "moon.stars.fill" }
        var color: Color { self == .checkIn ? .orange : .indigo }
    }

    var id = UUID()
    var kind: Kind
    var date = Date()
    var vehicleName: String
    var odometerKm: Double?
    var fuelPct: Double?
    var batteryV: Double?
    var codes: [String] = []
    var answers: [CheckAnswer]
    var notes: String = ""
    var shiftMinutes: Int?

    var issues: [CheckAnswer] { answers.filter { $0.result == .issue } }
    var summary: String {
        issues.isEmpty ? "All OK" : "\(issues.count) problem\(issues.count == 1 ? "" : "s"): " + issues.map(\.label).joined(separator: ", ")
    }
}

// MARK: - Today's shift on this phone

final class ShiftStore: ObservableObject {
    static let shared = ShiftStore()

    enum State: Equatable {
        case notStarted
        case onShift(since: Date)
        case finished(start: Date?, end: Date)
    }

    @Published private(set) var history: [VehicleCheck] = []
    @Published var items: [CheckItem] = CheckItem.standard
    @Published var sending = false
    @Published var lastError: String?

    private let historyKey = "shift.history"
    private let itemsKey = "shift.items"
    private var remindedDay: String?

    init() {
        if let d = UserDefaults.standard.data(forKey: historyKey),
           let h = try? JSONDecoder().decode([VehicleCheck].self, from: d) { history = h }
        if let d = UserDefaults.standard.data(forKey: itemsKey),
           let i = try? JSONDecoder().decode([CheckItem].self, from: d), !i.isEmpty { items = i }
    }

    var state: State {
        guard let last = history.last else { return .notStarted }
        switch last.kind {
        case .checkIn:
            // A shift left open for more than 20 hours counts as forgotten; the next day starts fresh.
            return Date().timeIntervalSince(last.date) < 20 * 3600 ? .onShift(since: last.date) : .notStarted
        case .checkOut:
            guard Calendar.current.isDateInToday(last.date) else { return .notStarted }
            let start = history.dropLast().last.flatMap { $0.kind == .checkIn ? $0.date : nil }
            return .finished(start: start, end: last.date)
        }
    }

    /// The check a driver should do next.
    var nextKind: VehicleCheck.Kind {
        if case .onShift = state { return .checkOut }
        return .checkIn
    }

    var lastCheckIn: VehicleCheck? { history.last(where: { $0.kind == .checkIn }) }

    func items(for kind: VehicleCheck.Kind) -> [CheckItem] { items.filter { $0.applies(to: kind) } }

    /// Saves the check on the phone, sends it to the fleet and tells the manager about problems.
    @MainActor
    func submit(_ check: VehicleCheck) async {
        var c = check
        if c.kind == .checkOut, let start = lastCheckIn?.date, case .onShift = state {
            c.shiftMinutes = Int(c.date.timeIntervalSince(start) / 60)
        }
        history.append(c)
        if history.count > 200 { history.removeFirst(history.count - 200) }
        save()
        scheduleCheckoutReminder(for: c)
        await upload(c)
    }

    @MainActor
    private func upload(_ c: VehicleCheck) async {
        guard let vid = FleetSync.shared.vehicleID, let uid = Backend.session?.userID else { return }
        struct Row: Encodable {
            let id: String; let vehicle_id: String; let driver_id: String; let kind: String; let created_at: Date
            let odometer_km: Double?; let fuel_pct: Double?; let battery_v: Double?; let codes: [String]
            let items: [CheckAnswer]; let issue_count: Int; let notes: String; let shift_minutes: Int?
        }
        let row = Row(id: c.id.uuidString, vehicle_id: vid, driver_id: uid, kind: c.kind.rawValue, created_at: c.date,
                      odometer_km: c.odometerKm, fuel_pct: c.fuelPct, battery_v: c.batteryV, codes: c.codes,
                      items: c.answers, issue_count: c.issues.count, notes: c.notes, shift_minutes: c.shiftMinutes)
        sending = true
        defer { sending = false }
        do {
            try await Backend.insert("vehicle_checks", [row])
            lastError = nil
            if !c.issues.isEmpty {
                FleetSync.shared.sendAlert(level: .warning,
                                           message: "\(c.kind.title) found \(c.summary.lowercased())",
                                           advice: c.issues.map { $0.note.isEmpty ? $0.label : "\($0.label): \($0.note)" }
                                               .joined(separator: ". "))
            }
        } catch {
            lastError = "Saved on this phone. It couldn't reach the fleet: \(error.localizedDescription)"
        }
    }

    /// Uses the fleet's own list when the manager has set one in the web app.
    @MainActor
    func loadFleetList(fleetID: String?) async {
        guard let fleetID else { return }
        struct Row: Decodable { let checklist: [CheckItem]? }
        guard let row = try? await Backend.select("fleets?select=checklist&id=eq.\(fleetID)", as: Row.self).first else { return }
        items = (row.checklist?.isEmpty == false ? row.checklist! : CheckItem.standard)
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: itemsKey) }
    }

    /// When the engine starts and the driver hasn't checked in today, remind them once.
    func remindIfNeeded(engineRunning: Bool) {
        guard engineRunning, FleetSync.shared.vehicleID != nil, state == .notStarted else { return }
        let day = Date().formatted(.iso8601.year().month().day())
        guard remindedDay != day else { return }
        remindedDay = day
        Notifier.shared.notify(key: "shift.checkin", title: "Start of day check",
                               body: "Take a minute for your vehicle check-in before you set off.",
                               level: .warning, force: true)
    }

    /// After a check-in, a reminder 10 hours later to check out. Checking out cancels it.
    private func scheduleCheckoutReminder(for c: VehicleCheck) {
        let center = UNUserNotificationCenter.current()
        let id = "carlume.shift.checkout"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard c.kind == .checkIn, FleetSync.shared.vehicleID != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "End of day check"
        content.body = "When you finish for the day, do your vehicle check-out."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10 * 3600, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func save() {
        if let d = try? JSONEncoder().encode(history) { UserDefaults.standard.set(d, forKey: historyKey) }
    }
}

// MARK: - Checks as the manager reads them

struct FleetCheck: Codable, Identifiable {
    let id: String
    let vehicle_id: String
    let driver_id: String?
    let kind: String
    let created_at: Date
    let odometer_km: Double?
    let fuel_pct: Double?
    let battery_v: Double?
    let codes: [String]
    let items: [CheckAnswer]
    let issue_count: Int
    let notes: String
    let shift_minutes: Int?

    var vehicleKind: VehicleCheck.Kind { kind == "check_out" ? .checkOut : .checkIn }
    var summary: String {
        let bad = items.filter { $0.result == .issue }
        return bad.isEmpty ? "All OK" : "\(bad.count) problem\(bad.count == 1 ? "" : "s"): " + bad.map(\.label).joined(separator: ", ")
    }
}
