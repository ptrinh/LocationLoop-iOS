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

    // MARK: - The app itself is gone

    private static let goneID = "loop.gone"
    private static var goneAt: Date?

    /// A notification set for later and moved on while the loop lives. An app that was ended,
    /// crashed or suspended cannot say so itself; this one then comes due by itself.
    /// `pause`: seconds until the loop wakes next. Called from the main actor only.
    static func armGone(coveringPause pause: Double) {
        let now = Date()
        // Still due comfortably after the next wakeup: leave it, to save the work.
        if let goneAt, goneAt.timeIntervalSince(now) >= pause + 60 { return }
        let delay = pause + 150
        let content = UNMutableNotificationContent()
        content.title = "LocationLoop stopped"
        content.body = "The app is no longer running, so the loop is off. Open LocationLoop to carry on."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        // Same identifier: replaces the one waiting.
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: goneID, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)))
        goneAt = now.addingTimeInterval(delay)
    }

    static func disarmGone() {
        goneAt = nil
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [goneID])
        center.removeDeliveredNotifications(withIdentifiers: [goneID])
    }

    static func clear() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [lostID])
        center.removePendingNotificationRequests(withIdentifiers: [lostID])
    }
}
