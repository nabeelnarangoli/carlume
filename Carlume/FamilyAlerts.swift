import Foundation
import UIKit

/// Sends serious warnings to a family member's phone as well.
///
/// It uses ntfy, a free, open-source push service: the family member installs the free
/// "ntfy" app (iPhone or Android) and subscribes to this car's private channel name.
/// The phone posts the alert there; nothing else about the car or you is sent.
/// The channel name is long and random, but anyone who learns it could read the alerts,
/// so share it only with family. A business version can point this at its own ntfy server.
final class FamilyAlerts: ObservableObject {
    static let shared = FamilyAlerts()

    enum Level: String, CaseIterable, Identifiable {
        case urgent = "Urgent only", warnings = "Urgent and warnings"
        var id: String { rawValue }
    }

    private enum Key {
        static let on = "family.on"
        static let topic = "family.topic"
        static let server = "family.server"
        static let level = "family.level"
    }

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: Key.on) } }
    @Published var topic: String { didSet { UserDefaults.standard.set(topic, forKey: Key.topic) } }
    @Published var server: String { didSet { UserDefaults.standard.set(server, forKey: Key.server) } }
    @Published var level: Level { didSet { UserDefaults.standard.set(level.rawValue, forKey: Key.level) } }
    @Published var lastResult: String?

    private var lastSent: [String: Date] = [:]

    init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: Key.on)
        server = d.string(forKey: Key.server) ?? "https://ntfy.sh"
        level = Level(rawValue: d.string(forKey: Key.level) ?? "") ?? .urgent
        if let t = d.string(forKey: Key.topic), !t.isEmpty {
            topic = t
        } else {
            let t = Self.newTopic()
            topic = t
            d.set(t, forKey: Key.topic)
        }
    }

    static func newTopic() -> String {
        let chars = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return "carlume-" + String((0..<20).map { _ in chars.randomElement()! })
    }

    var subscribeLink: String { server.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + topic }

    var inviteText: String {
        "I've set up car alerts for you. Install the free \"ntfy\" app, tap +, and subscribe to: \(topic)\n" +
        (server == "https://ntfy.sh" ? "" : "Server: \(server)\n") +
        "You'll get a notification if my car has a serious problem."
    }

    func send(title: String, body: String, level alertLevel: AlertLevel, force: Bool = false) {
        guard enabled || force else { return }
        guard force || alertLevel == .danger || (alertLevel == .warning && level == .warnings) else { return }
        // Same alert at most every 30 minutes.
        if !force, let last = lastSent[title + body], Date().timeIntervalSince(last) < 1800 { return }
        lastSent[title + body] = Date()
        guard let url = URL(string: subscribeLink) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(body.utf8)
        req.setValue(title, forHTTPHeaderField: "Title")
        req.setValue(alertLevel == .danger ? "5" : "4", forHTTPHeaderField: "Priority")
        req.setValue(alertLevel == .danger ? "rotating_light" : "warning", forHTTPHeaderField: "Tags")
        // Give the request time to finish if the app is in the background.
        var task: UIBackgroundTaskIdentifier = .invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, err in
            let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            DispatchQueue.main.async {
                self?.lastResult = ok ? "Sent \(Date().formatted(date: .omitted, time: .shortened))"
                                      : "Couldn't send: \(err?.localizedDescription ?? "the server said no")"
                UIApplication.shared.endBackgroundTask(task)
            }
        }.resume()
    }

    func sendTest(carName: String) {
        send(title: "\(carName): test", body: "This is a test from Carlume. Real alerts look like this.", level: .danger, force: true)
    }
}
