import Foundation
import SwiftUI
import AlarmKit
import AppIntents
import UserNotifications
import AlarmCore

/// Required by AlarmKit's attributes; the app keeps its data in its own store.
struct AlarmFoldersMetadata: AlarmMetadata {}

/// The alarm's secondary button: opens the app on the Re-remind sheet.
/// (AlarmKit allows the system Stop button plus one button of our own.)
struct OpenReRemindIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Re-remind"
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Item")
    var itemID: String

    init() {}
    init(itemID: String) { self.itemID = itemID }

    @MainActor
    func perform() async throws -> some IntentResult {
        Router.shared.reRemindItemID = UUID(uuidString: itemID)
        return .result()
    }
}

/// AlarmKit for medium/high, local notifications for low.
struct SystemBackend: AlertBackend {
    func currentState() async throws -> ScheduledState {
        let alarms = (try? AlarmManager.shared.alarms) ?? []
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return ScheduledState(
            alarmKit: Set(alarms.map(\.id)),
            notifications: Set(pending.compactMap { UUID(uuidString: String($0.identifier.prefix(36))) }),
            alerting: Set(alarms.filter { $0.state == .alerting }.map(\.id)))
    }

    func schedule(_ alert: PlannedAlert) async throws {
        switch alert.channel {
        case .alarmKit: try await scheduleAlarm(alert)
        case .notification: try await scheduleNotification(alert)
        }
    }

    func cancel(id: UUID, channel: Channel) async throws {
        switch channel {
        case .alarmKit:
            try AlarmManager.shared.cancel(id: id)
        case .notification:
            let center = UNUserNotificationCenter.current()
            let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(id.uuidString) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    private func scheduleAlarm(_ a: PlannedAlert) async throws {
        let manager = AlarmManager.shared
        if manager.authorizationState == .notDetermined {
            _ = try await manager.requestAuthorization()
        }
        let schedule: Alarm.Schedule
        switch a.schedule {
        case .once(let date):
            schedule = .fixed(date)
        case .weekly(let time, let days):
            schedule = .relative(.init(
                time: .init(hour: time.hour, minute: time.minute),
                repeats: .weekly(days.calendarWeekdays.map(Self.weekday))))
        }
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: a.title),
            secondaryButton: AlarmButton(text: "Re-remind…", textColor: .white, systemImageName: "bell.badge"),
            secondaryButtonBehavior: .custom)
        let attributes = AlarmAttributes<AlarmFoldersMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: AlarmFoldersMetadata(),
            tintColor: .orange)
        let configuration = AlarmManager.AlarmConfiguration<AlarmFoldersMetadata>.alarm(
            schedule: schedule,
            attributes: attributes,
            secondaryIntent: OpenReRemindIntent(itemID: a.itemID.uuidString))
        _ = try await manager.schedule(id: a.id, configuration: configuration)
    }

    private func scheduleNotification(_ a: PlannedAlert) async throws {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.sound = .default
        content.userInfo = ["itemID": a.itemID.uuidString]
        switch a.schedule {
        case .once(let date):
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            try await center.add(UNNotificationRequest(
                identifier: a.id.uuidString, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        case .weekly(let time, let days):
            for weekday in days.calendarWeekdays {
                var parts = DateComponents()
                parts.weekday = weekday; parts.hour = time.hour; parts.minute = time.minute
                try await center.add(UNNotificationRequest(
                    identifier: "\(a.id.uuidString)#\(weekday)", content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)))
            }
        }
    }

    private static func weekday(_ calendarWeekday: Int) -> Locale.Weekday {
        [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday][calendarWeekday - 1]
    }
}

/// Opens the Re-remind sheet when a low-miss notification is tapped.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["itemID"] as? String).flatMap(UUID.init(uuidString:))
        await MainActor.run { Router.shared.reRemindItemID = id }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
