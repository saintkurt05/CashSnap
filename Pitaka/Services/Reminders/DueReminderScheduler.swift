import Foundation
import UserNotifications

/// Keeps the pending due reminders the same as the ledger. `AutoLogNotificationManager` receives the taps.
@MainActor
final class DueReminderScheduler {
    static let shared = DueReminderScheduler()

    private let center: any ReminderCenter
    private var last: Task<Void, Never>?

    init(center: any ReminderCenter = UNUserNotificationCenter.current()) { self.center = center }

    /// Whether reminders may be shown. Asks the first time, so call it only when the person turns them on.
    func requestPermission() async -> Bool {
        if await center.authorizationStatus() == .notDetermined { await center.askPermission() }
        return await isAllowed()
    }

    func isAllowed() async -> Bool {
        let status = await center.authorizationStatus()
        return status != .notDetermined && status != .denied
    }

    /// Adds what is missing, rewrites what changed and removes the rest, such as a bill that is now paid.
    /// `isSeen` also clears those on show: the app is open, and says what is due itself. Never asks for permission.
    func refresh(_ reminders: [DueReminder], isHidden: Bool, isSeen: Bool) async {
        // One at a time and in order, so an older list never lands on top of a newer one.
        let previous = last
        let task = Task { await previous?.value; await update(reminders, isHidden: isHidden, isSeen: isSeen) }
        last = task
        await task.value
    }

    private func update(_ reminders: [DueReminder], isHidden: Bool, isSeen: Bool) async {
        if isSeen { center.removeDelivered(await center.deliveredReminders(DueReminder.prefix).map(\.identifier)) }
        let wanted = await isAllowed() ? reminders : []
        let pending = await center.pendingReminders(DueReminder.prefix)
        let identifiers = Set(wanted.map(\.identifier))
        center.removePending(pending.map(\.identifier).filter { !identifiers.contains($0) })
        for reminder in wanted {
            let content = Self.content(for: reminder, isHidden: isHidden)
            if let old = pending.first(where: { $0.identifier == reminder.identifier })?.content, old.title == content.title, old.body == content.body { continue }
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.dateComponents, repeats: false)
            do { try await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)) } catch {
                // The old one may name something that is paid or private by now.
                center.removePending([reminder.identifier])
            }
        }
    }

    static func content(for reminder: DueReminder, isHidden: Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body(isHidden: isHidden)
        content.sound = .default
        content.userInfo = [DueReminder.screenKey: reminder.screen.rawValue]
        return content
    }
}

extension DueReminder {
    /// The screen a tap opens, or nil when it isn’t about a due reminder or was only dismissed.
    nonisolated static func screen(for actionIdentifier: String, userInfo: [AnyHashable: Any]) -> AppNavigation.Screen? {
        guard actionIdentifier == UNNotificationDefaultActionIdentifier else { return nil }
        return (userInfo[screenKey] as? String).flatMap(AppNavigation.Screen.init)
    }
}
