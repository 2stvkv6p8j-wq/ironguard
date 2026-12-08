import BackupCore
import Foundation
import IGCore
import SavingsCore
import UserNotifications

/// All local notifications. Wording is neutral by default ("hide details on Lock Screen"),
/// because a phone screen can be seen by others. Nothing is sent to a server.
enum NotificationService {
    enum ID {
        static let savingsPrefix = "ig.savings.weekday."
        static let behind = "ig.savings.behind"
        static let lockEnd = "ig.lock.end"
        static let profilePrefix = "ig.profile."
        static let backup = "ig.backup.reminder"
        static let checkIn = "ig.checkin"
    }

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    private static func content(_ titleKey: String, _ bodyKey: String, args: [CVarArg] = [], route: String) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = String(localized: String.LocalizationValue(titleKey))
        c.body = String(format: String(localized: String.LocalizationValue(bodyKey)), arguments: args)
        c.userInfo = ["route": route]
        c.sound = .default
        return c
    }

    static func reschedule(settings s: AppSettingsSnapshot, goals: [SavingsGoal], today: CalendarDay,
                           lockEndsAt: Date?, profileReminders: [Date], lastBackupAt: Date?) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("ig.") }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        // 1. Savings reminders on chosen weekdays.
        if let hour = s.savingsReminderHour, !goals.filter({ !$0.archived }).isEmpty {
            for wd in s.savingsReminderWeekdays {
                let trig = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: hour, minute: 0, weekday: wd), repeats: true)
                try? await center.add(UNNotificationRequest(identifier: ID.savingsPrefix + "\(wd)",
                    content: content("notif.savings.title", "notif.savings.body", route: "money"), trigger: trig))
            }
        }

        // 2. Behind-schedule alert: tomorrow at the reminder hour, only if a goal is behind by > 1 day.
        if s.behindScheduleAlerts {
            let behind = goals.filter { !$0.archived }.compactMap { g -> (SavingsGoal, Int)? in
                let sum = SavingsEngine.summary(g, today: today)
                guard let d = sum.aheadDaysX10, d < -10, !sum.completed else { return nil }
                return (g, -d / 10)
            }.max { $0.1 < $1.1 }
            if case let (g, days)? = behind {
                let body = s.hideDetailsOnLockScreen ? "notif.behind.body_private" : "notif.behind.body"
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: .now.addingTimeInterval(86_400))
                comps.hour = s.savingsReminderHour ?? 19
                let args: [CVarArg] = s.hideDetailsOnLockScreen ? [] : [g.name, days]
                try? await center.add(UNNotificationRequest(identifier: ID.behind,
                    content: content("notif.behind.title", body, args: args, route: "money"),
                    trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
            }
        }

        // 3. Lock end (so the user knows to open the app to lift Screen Time shields).
        if let end = lockEndsAt, end > .now {
            try? await center.add(UNNotificationRequest(identifier: ID.lockEnd,
                content: content("notif.lockend.title", "notif.lockend.body", route: "protect"),
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: end.timeIntervalSinceNow, repeats: false)))
        }

        // 4. Provisioning-profile expiry warnings (7d, 3d, 1d, 6h before).
        for (i, at) in profileReminders.enumerated() where at > .now {
            try? await center.add(UNNotificationRequest(identifier: ID.profilePrefix + "\(i)",
                content: content("notif.profile.title", "notif.profile.body", route: "renew"),
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: at.timeIntervalSinceNow, repeats: false)))
        }

        // 5. Backup reminder 30 days after the last backup.
        let due = (lastBackupAt ?? .now).addingTimeInterval(30 * 86_400)
        if due > .now {
            try? await center.add(UNNotificationRequest(identifier: ID.backup,
                content: content("notif.backup.title", "notif.backup.body", route: "backup"),
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: due.timeIntervalSinceNow, repeats: false)))
        }

        // 6. Optional evening check-in.
        if s.checkInReminder {
            try? await center.add(UNNotificationRequest(identifier: ID.checkIn,
                content: content("notif.checkin.title", "notif.checkin.body", route: "journey"),
                trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 21, minute: 0), repeats: true)))
        }
    }
}
