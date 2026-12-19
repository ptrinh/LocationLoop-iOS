import UserNotifications

/// Tells the owner when the real location is visible while the app is not in front.
enum Notifier {
    private static let lostID = "loop.lost"

    static func askOnce() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    static func realLocationVisible(reason: String) {
        let content = UNMutableNotificationContent()
        content.title = "Real location visible"
        content.body = "LocationLoop lost the connection: \(reason)"
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: lostID, content: content, trigger: nil))
    }

    static func clear() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [lostID])
        center.removePendingNotificationRequests(withIdentifiers: [lostID])
    }
}
