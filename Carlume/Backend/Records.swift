import Foundation
import SwiftUI
import UserNotifications

// MARK: - Incidents and accidents

struct Incident: Codable, Identifiable, Hashable {
    var id: String
    var fleet_id: String
    var vehicle_id: String?
    var reported_by: String?
    var driver_id: String?
    var kind: String                // issue, accident
    var title: String
    var description: String
    var severity: String            // low, medium, high
    var happened_at: Date
    var location: String
    var injuries: Bool
    var other_party: String
    var police_report: String
    var odometer_km: Double?
    var photos: [String]
    var status: String              // open, in_progress, resolved
    var manager_note: String
    var created_at: Date?

    var isAccident: Bool { kind == "accident" }
    var icon: String { isAccident ? "car.side.rear.and.collision.and.car.side.front" : "wrench.and.screwdriver.fill" }
    var tint: Color { isAccident ? .red : .orange }
    var statusTitle: String {
        switch status {
        case "in_progress": return "Being handled"
        case "resolved": return "Resolved"
        default: return "Open"
        }
    }
    var statusColor: Color { status == "resolved" ? .green : (status == "in_progress" ? .blue : .orange) }
    var severityColor: Color { severity == "high" ? .red : (severity == "low" ? .green : .orange) }
}

// MARK: - Documents with expiry dates

enum DocKind: String, CaseIterable, Identifiable {
    case licence, emirates_id, passport, visa, registration, insurance, inspection, permit, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .licence: return "Driving licence"
        case .emirates_id: return "National ID"
        case .passport: return "Passport"
        case .visa: return "Visa / residence"
        case .registration: return "Vehicle registration"
        case .insurance: return "Insurance"
        case .inspection: return "Inspection / test"
        case .permit: return "Permit"
        case .other: return "Other"
        }
    }
    var icon: String {
        switch self {
        case .licence: return "person.text.rectangle.fill"
        case .emirates_id: return "person.crop.rectangle.fill"
        case .passport: return "book.closed.fill"
        case .visa: return "globe"
        case .registration: return "car.fill"
        case .insurance: return "shield.lefthalf.filled"
        case .inspection: return "checkmark.seal.fill"
        case .permit: return "doc.badge.gearshape.fill"
        case .other: return "doc.fill"
        }
    }
    var tint: Color {
        switch self {
        case .licence, .emirates_id, .passport, .visa: return .blue
        case .registration, .inspection: return .teal
        case .insurance: return .indigo
        case .permit, .other: return .gray
        }
    }
    static func forDriver() -> [DocKind] { [.licence, .emirates_id, .passport, .visa, .permit, .other] }
    static func forVehicle() -> [DocKind] { [.registration, .insurance, .inspection, .permit, .other] }
}

struct FleetDocument: Codable, Identifiable, Hashable {
    var id: String
    var fleet_id: String?
    var owner_type: String          // driver, vehicle
    var driver_id: String?
    var vehicle_id: String?
    var kind: String
    var title: String
    var number: String
    var issued_on: String?          // yyyy-MM-dd
    var expires_on: String?
    var remind_days: Int
    var note: String
    var file_path: String?

    var docKind: DocKind { DocKind(rawValue: kind) ?? .other }
    var name: String { title.isEmpty ? docKind.title : title }
    var expiry: Date? { expires_on.flatMap { DocDates.parse($0) } }

    enum State { case none, ok, soon, expired }
    var state: State {
        guard let e = expiry else { return .none }
        let days = DocDates.daysUntil(e)
        if days < 0 { return .expired }
        return days <= remind_days ? .soon : .ok
    }
    var stateColor: Color {
        switch state {
        case .expired: return .red
        case .soon: return .orange
        case .ok: return .green
        case .none: return .secondary
        }
    }
    var stateText: String {
        guard let e = expiry else { return "No expiry date" }
        let d = DocDates.daysUntil(e)
        if d < 0 { return "Expired \(-d) day\(d == -1 ? "" : "s") ago" }
        if d == 0 { return "Expires today" }
        return d <= remind_days ? "Expires in \(d) day\(d == 1 ? "" : "s")" : "Valid until \(e.formatted(date: .abbreviated, time: .omitted))"
    }
}

enum DocDates {
    private static let f: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func parse(_ s: String) -> Date? { f.date(from: String(s.prefix(10))) }
    static func string(_ d: Date) -> String { f.string(from: d) }
    static func daysUntil(_ d: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
    }
}

/// Phone reminders for documents: one when the reminder window opens and one on the expiry day,
/// at 9 in the morning. iOS keeps up to 64 waiting, so only the nearest ones are set.
enum DocReminders {
    private static let prefix = "carlume.doc."

    static func schedule(_ docs: [FleetDocument], ownerName: (FleetDocument) -> String) {
        // Work out the names now: the callback below runs later, after this function returns.
        let names = Dictionary(docs.map { ($0.id, ownerName($0)) }, uniquingKeysWith: { a, _ in a })
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
            var requests: [(Date, UNNotificationRequest)] = []
            for d in docs {
                guard let expiry = d.expiry else { continue }
                let who = names[d.id] ?? ""
                let early = Calendar.current.date(byAdding: .day, value: -d.remind_days, to: expiry) ?? expiry
                for (when, tag, body) in [
                    (early, "soon", "\(d.name) for \(who) expires on \(expiry.formatted(date: .abbreviated, time: .omitted)). Time to renew."),
                    (expiry, "due", "\(d.name) for \(who) expires today."),
                ] {
                    var c = Calendar.current.dateComponents([.year, .month, .day], from: when)
                    c.hour = 9
                    guard let fire = Calendar.current.date(from: c), fire > Date() else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = tag == "due" ? "Document expires today" : "Document renewal"
                    content.body = body
                    content.sound = .default
                    let trigger = UNCalendarNotificationTrigger(dateMatching: c, repeats: false)
                    requests.append((fire, UNNotificationRequest(identifier: prefix + d.id + "." + tag, content: content, trigger: trigger)))
                }
            }
            for (_, r) in requests.sorted(by: { $0.0 < $1.0 }).prefix(50) { center.add(r) }
        }
    }
}

// MARK: - Files in the fleet-files bucket

extension Backend {
    /// Uploads a photo or PDF to fleet-files/<fleet>/<me>/<name> and returns its path.
    static func uploadFile(fleetID: String, data: Data, ext: String, contentType: String) async throws -> String {
        guard let uid = session?.userID else { throw Failure(message: "Sign in first.") }
        let path = "\(fleetID)/\(uid)/\(UUID().uuidString.lowercased()).\(ext)"
        try await storageRequest("storage/v1/object/fleet-files/" + path, method: "POST", body: data, contentType: contentType)
        return path
    }

    static func downloadFile(_ path: String) async throws -> Data {
        try await storageRequest("storage/v1/object/authenticated/fleet-files/" + path, method: "GET", body: nil, contentType: nil)
    }

    static func deleteFile(_ path: String) async {
        _ = try? await storageRequest("storage/v1/object/fleet-files/" + path, method: "DELETE", body: nil, contentType: nil)
    }

    @discardableResult
    private static func storageRequest(_ path: String, method: String, body: Data?, contentType: String?) async throws -> Data {
        guard let base = url, let full = URL(string: path, relativeTo: base) else {
            throw Failure(message: "Fleet mode isn't set up in this copy of the app yet.")
        }
        var req = URLRequest(url: full)
        req.httpMethod = method
        req.httpBody = body
        req.timeoutInterval = 60
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization")
        if let contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            struct E: Decodable { let message: String?; let error: String? }
            let e = try? JSONDecoder().decode(E.self, from: data)
            throw Failure(message: e?.message ?? e?.error ?? "The file couldn't be sent (error \(code)).")
        }
        return data
    }
}

/// Shows a photo kept in the private bucket.
struct StoredImage: View {
    let path: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if failed {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task {
            guard image == nil else { return }
            if let data = try? await Backend.downloadFile(path), let img = UIImage(data: data) { image = img } else { failed = true }
        }
    }
}

extension UIImage {
    /// A smaller JPEG for upload, so a photo from the camera stays well under the 10 MB limit.
    func uploadJPEG(maxSide: CGFloat = 1600) -> Data? {
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let img = UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
        return img.jpegData(compressionQuality: 0.75)
    }
}
