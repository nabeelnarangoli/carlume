import Foundation
import UserNotifications

/// iPhone notifications, sent by the phone itself (no server, no internet needed).
/// They show on the lock screen like any app's.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private var lastSent: [String: Date] = [:]
    var repeatAfter: TimeInterval = 30 * 60     // same alert not repeated within 30 min

    /// Forget which alerts were sent recently (used when Demo mode ends, so a real
    /// code isn't held back because the demo just showed the same one).
    func resetCooldowns() { lastSent = [:] }

    func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notify(key: String, title: String, body: String, level: AlertLevel, force: Bool = false) {
        if level == .info && !force { return }
        let now = Date()
        if !force, let last = lastSent[key], now.timeIntervalSince(last) < repeatAfter { return }
        lastSent[key] = now
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "acadia"
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // Show notifications even while the app is open on screen.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
