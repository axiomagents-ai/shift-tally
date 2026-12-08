import Foundation
import ShiftTallyCore
import UserNotifications

@MainActor
final class MissedClockOutReminder {
    static let delay: TimeInterval = 12 * 3600
    private static let identifier = "shift-tally.missed-clock-out"
    private var pendingUpdate: Task<Void, Never>?

    static func requestOptIn() async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            return try await center.requestAuthorization(options: [.alert, .sound])
        }
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    func sync(shift: Shift?, report: @escaping (String?) -> Void) {
        // Wait for an earlier add to complete before canceling or replacing it.
        let prior = pendingUpdate
        pendingUpdate = Task {
            await prior?.value
            let center = UNUserNotificationCenter.current()
            let ids = [Self.identifier]
            guard let shift else {
                center.removePendingNotificationRequests(withIdentifiers: ids)
                center.removeDeliveredNotifications(withIdentifiers: ids)
                report(nil)
                return
            }

            let settings = await center.notificationSettings()
            guard settings.authorizationStatus != .notDetermined, settings.authorizationStatus != .denied,
                  settings.alertSetting == .enabled else {
                center.removePendingNotificationRequests(withIdentifiers: ids)
                center.removeDeliveredNotifications(withIdentifiers: ids)
                report("Allow Shift Tally notifications in iPhone Settings for this reminder.")
                return
            }

            let remaining = shift.start.addingTimeInterval(Self.delay).timeIntervalSinceNow
            guard remaining > 0 else {
                center.removePendingNotificationRequests(withIdentifiers: ids)
                report(nil)
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "Shift Tally"
            content.body = "Your shift may still be running. Check your clock."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, remaining), repeats: false)
            let request = UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger)
            do {
                try await center.add(request)
                report(nil)
            } catch {
                center.removePendingNotificationRequests(withIdentifiers: ids)
                report("The clock-out reminder couldn’t be scheduled. Your clock still works.")
            }
        }
    }
}
