import Foundation
import UserNotifications
import WatchKit

/// An optional local alert when the unread count rises during a background refresh. X has
/// no push for other apps and Perch has no server, so this is as soon as watchOS wakes the
/// app (roughly every half hour, at its own pace). Off until the owner turns it on.
@MainActor
enum UnreadAlerts {
    static let enabledKey = "perch.alerts.unread"
    private static let identifier = "perch.unread"
    /// The count the last alert (or the last look at the list) was about.
    private static let lastKey = "perch.alerts.lastCount"
    /// Whose count that was: another account's says nothing about this one.
    private static let lastAccountKey = "perch.alerts.lastAccount"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Asks watchOS for permission; false when it was refused.
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// After a background refresh. Alerts only when the count went up since the last time,
    /// and never while the app is on screen. Nothing is marked as seen on X.
    /// Only with an answer from X: a failed check stored 0, and the next one alerted again.
    static func update(unread: Int, account: String?) async {
        let defaults = UserDefaults.standard
        // No account noted yet = the count is from before the update.
        let noted = defaults.string(forKey: lastAccountKey)
        let last = noted == nil || noted == account ? defaults.integer(forKey: lastKey) : 0
        defaults.set(unread, forKey: lastKey)
        defaults.set(account, forKey: lastAccountKey)
        // Read on the iPhone meanwhile: "4 new" is no longer true.
        if unread == 0 { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier]) }
        guard isEnabled, unread > last, WKApplication.shared().applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Perch"
        content.body = unread == 1 ? "You have 1 new notification" : "You have \(unread) new notifications"
        content.sound = .default
        // One identifier: a newer count replaces the older alert instead of stacking up.
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    /// The list was read: the alert is out of date.
    static func clear() {
        UserDefaults.standard.set(0, forKey: lastKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}

/// Tapping the alert opens the notifications list.
final class UnreadAlertsDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UnreadAlertsDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        await MainActor.run { LaunchTarget.shared.showNotifications() }
    }
}
