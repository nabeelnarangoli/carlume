import Foundation
import SwiftUI
import UserNotifications

/// Where the next service stands, from the last service (odometer and date) and the
/// interval set in Settings > Your vehicle. Whichever comes first, distance or time, counts.
struct ServiceStatus {
    enum State { case unknown, ok, soon, due }

    var state: State = .unknown
    var nextKm: Double?
    var kmLeft: Double?          // negative when overdue
    var nextDate: Date?
    var daysLeft: Int?           // negative when overdue
    var progress: Double?        // 0...1 of the way from the last service to the next
    var hoursLeft: Double?       // engine hours, negative when overdue

    var color: Color {
        switch state {
        case .unknown: return .secondary
        case .ok: return .green
        case .soon: return .orange
        case .due: return .red
        }
    }

    /// Short line, e.g. "Service in 1,240 km" or "Service due".
    var short: String {
        switch state {
        case .unknown: return "Set last service"
        case .due: return "Service due"
        default:
            if let k = kmLeft { return "Service in \(ServiceStatus.km(k))" }
            if let d = daysLeft { return "Service in \(d) days" }
            return "Service"
        }
    }

    /// Why it's due or due soon, in plain words.
    var reason: String {
        var parts: [String] = []
        if let k = kmLeft {
            parts.append(k <= 0 ? "\(ServiceStatus.km(-k)) past the service distance" : "\(ServiceStatus.km(k)) to go")
        }
        if let h = hoursLeft {
            parts.append(h <= 0 ? "\(Int(-h)) engine hours past the interval" : "\(Int(h)) engine hours to go")
        }
        if let d = daysLeft, let date = nextDate {
            let when = date.formatted(date: .abbreviated, time: .omitted)
            parts.append(d < 0 ? "date passed on \(when)" : (d == 0 ? "due today" : "by \(when)"))
        }
        return parts.joined(separator: ", ")
    }

    /// A distance kept in km, shown in the region's unit.
    static func km(_ v: Double) -> String { Units.distText(v) }
}

extension VehicleProfile {
    var service: ServiceStatus {
        var s = ServiceStatus()
        var kmState: ServiceStatus.State?
        var dateState: ServiceStatus.State?

        if let last = lastServiceKm, serviceEveryKm > 0 {
            let next = last + serviceEveryKm
            s.nextKm = next
            if let now = odometerKm {
                let left = next - now
                s.kmLeft = left
                s.progress = max(0, min(1, (now - last) / serviceEveryKm))
                kmState = left <= 0 ? .due : (left <= serviceRemindKm ? .soon : .ok)
            }
        }
        if let lastDate = lastServiceDate, serviceEveryMonths > 0,
           let next = Calendar.current.date(byAdding: .month, value: serviceEveryMonths, to: lastDate) {
            s.nextDate = next
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                                       to: Calendar.current.startOfDay(for: next)).day ?? 0
            s.daysLeft = days
            dateState = days <= 0 ? .due : (days <= 14 ? .soon : .ok)
            if s.progress == nil {
                let total = next.timeIntervalSince(lastDate)
                s.progress = total > 0 ? max(0, min(1, Date().timeIntervalSince(lastDate) / total)) : nil
            }
        }
        var hourState: ServiceStatus.State?
        if serviceEveryHours > 0, let last = lastServiceHours, let now = engineHours {
            let left = last + serviceEveryHours - now
            s.hoursLeft = left
            hourState = left <= 0 ? .due : (left <= max(5, serviceEveryHours * 0.05) ? .soon : .ok)
            if s.progress == nil { s.progress = max(0, min(1, (now - last) / serviceEveryHours)) }
        }
        let states = [kmState, dateState, hourState].compactMap { $0 }
        if states.contains(.due) { s.state = .due }
        else if states.contains(.soon) { s.state = .soon }
        else if !states.isEmpty { s.state = .ok }
        return s
    }

    /// Changes when a new service is recorded, so each service cycle gets its own reminders.
    var serviceCycleID: String {
        "\(Int(lastServiceKm ?? -1))|\(Int(lastServiceDate?.timeIntervalSince1970 ?? 0))|\(Int(serviceEveryKm))|\(serviceEveryMonths)|\(Int(lastServiceHours ?? -1))|\(Int(serviceEveryHours))"
    }

    /// The parts that decide the date reminder.
    var serviceDateKey: String {
        "\(Int(lastServiceDate?.timeIntervalSince1970 ?? 0))|\(serviceEveryMonths)|\(displayName)"
    }
}

/// The date-based reminder is booked with iOS ahead of time, so it arrives on the day
/// even if the app isn't running. Distance can only be checked while the app reads the car.
enum ServiceReminder {
    static let id = "service-date-reminder"

    static func scheduleDateReminder(for p: VehicleProfile) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard let next = p.service.nextDate else { return }
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: next)
        parts.hour = 9
        guard let fire = Calendar.current.date(from: parts), fire > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(p.displayName): service due"
        content.body = "It's \(p.serviceEveryMonths) months since the last service. Book a service, then tap \"I just had a service\" in Settings > Your vehicle."
        content.sound = .default
        content.threadIdentifier = "service"
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}


/// One service in the car's history. Kept on the phone and exportable for resale.
struct ServiceRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var km: Double?
    var engineHours: Double?
    var note: String

    static func csv(_ list: [ServiceRecord], car: VehicleProfile) -> URL? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var text = "# Service history for \(car.displayName) (\(car.title))\(car.vin.isEmpty ? "" : ", VIN " + car.vin)\n"
        text += "date,odometer_\(Units.distUnit),engine_hours,work_done\n"
        for r in list.sorted(by: { $0.date < $1.date }) {
            text += [f.string(from: r.date),
                     r.km.map { String(Int(Units.dist($0).rounded())) } ?? "",
                     r.engineHours.map { String(Int($0.rounded())) } ?? "",
                     q(r.note)].joined(separator: ",") + "\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Carlume-service-history.csv")
        do { try text.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
}
