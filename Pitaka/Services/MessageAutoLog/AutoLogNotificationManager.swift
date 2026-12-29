import Foundation
import UserNotifications

/// Says what was logged without asking, and offers to undo it. Also passes on answers to cool-off reminders
/// and taps on due reminders, because the system has room for one delegate and one set of categories.
@MainActor
final class AutoLogNotificationManager: NSObject {
    static let shared = AutoLogNotificationManager()
    private static let category = "autoLogged", undo = "undo", rowKey = "transaction"
    private var center: UNUserNotificationCenter { .current() }

    /// Called at launch, before the system delivers an Undo that started the app.
    func start() {
        // Unlocking first, so nobody holding a locked phone can delete entries.
        let action = UNNotificationAction(identifier: Self.undo, title: "Undo", options: [.destructive, .authenticationRequired])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [action], intentIdentifiers: []), CoolOffNotificationScheduler.category])
        center.delegate = self
    }

    func status() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }
    func requestPermission() async { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }

    /// Nothing is said about adverts, codes and messages already logged.
    func post(_ outcome: MessageIngestionProcessor.Outcome, defaults: UserDefaults = .standard) async {
        let content = UNMutableNotificationContent()
        switch outcome {
        case .ignored, .duplicate: return
        case .unclear: content.body = "A bank message couldn’t be logged on its own. Open CashSnap and paste it into Brain dump."
        case let .logged(row, entry):
            // The Lock Screen shows this to anyone.
            let isHidden = defaults.bool(forKey: AppLock.storageKey) || defaults.bool(forKey: PrivacyMode.storageKey)
            content.body = isHidden ? "Logged a bank message." : entry.summary
            content.categoryIdentifier = Self.category
            content.userInfo = [Self.rowKey: row.id.uuidString]
        }
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private func undo(_ id: UUID) async {
        do { try MessageIngestionProcessor(context: ExpenseLogger.sharedContext()).undo(id) } catch {
            let content = UNMutableNotificationContent()
            content.body = "That entry couldn’t be undone. Delete it in Activity."
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}

/// With completion handlers, not `async`: iOS stops the app if the handler is called off the main thread, and the async versions do that.
extension AutoLogNotificationManager: @preconcurrency UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let (action, item) = CoolOffNotificationScheduler.action(for: response.actionIdentifier, userInfo: response.notification.request.content.userInfo) {
            Task { await CoolOffRequest.shared.answer(action, for: item); completionHandler() }
            return
        }
        if let screen = DueReminder.screen(for: response.actionIdentifier, userInfo: response.notification.request.content.userInfo) {
            DueReminderRequest.shared.screen = screen
            return completionHandler()
        }
        guard response.actionIdentifier == Self.undo, let raw = response.notification.request.content.userInfo[Self.rowKey] as? String, let id = UUID(uuidString: raw) else {
            return completionHandler()
        }
        Task { await undo(id); completionHandler() }
    }
}
