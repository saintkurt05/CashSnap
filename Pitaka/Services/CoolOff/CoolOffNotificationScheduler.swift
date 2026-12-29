import Foundation
import UserNotifications

/// Says once, at a decent hour, that a pause is over. `AutoLogNotificationManager` owns the centre's delegate and
/// registers `category` along with its own, because registering replaces every category.
@MainActor
final class CoolOffNotificationScheduler: CoolOffNotificationScheduling {
    static let shared = CoolOffNotificationScheduler()

    private let center: any ReminderCenter
    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: () -> Calendar
    /// Counts calls, so work that was waiting can tell that a cancellation came after it.
    private var turn = 0
    private var cancelledAt: [String: Int] = [:]
    private var last: Task<Void, Never>?

    init(center: any ReminderCenter = UNUserNotificationCenter.current(), defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now },
         calendar: @escaping () -> Calendar = CoolOffNotificationScheduler.localCalendar) {
        self.center = center
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
    }

    // MARK: What it says

    static func notificationContent(for reminder: CoolOffReminder, isPrivacyModeEnabled: Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let length = reminder.durationHours.map { $0 == CoolOffDurationOption.days7.rawValue ? "7-Day " : "\($0)h " } ?? ""
        content.title = "\(length)Cool-Off Complete"
        content.body = isPrivacyModeEnabled ? "A paused purchase is ready for your decision." : "Still want \(shortened(reminder.title)) (\(Format.money(reminder.price)))?"
        content.sound = .default
        content.categoryIdentifier = CoolOffNotificationAction.categoryIdentifier
        content.userInfo = [CoolOffNotificationAction.itemKey: reminder.itemID.uuidString]
        return content
    }

    /// One line, and short enough that the amount and the question still show.
    private static func shortened(_ title: String) -> String {
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 60 ? line.prefix(59).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    static var category: UNNotificationCategory {
        // Unlocking first, so nobody holding a locked phone can decide.
        let actions = [
            UNNotificationAction(identifier: CoolOffNotificationAction.skipAndKeep.rawValue, title: "Skip & Keep", options: .authenticationRequired),
            UNNotificationAction(identifier: CoolOffNotificationAction.extend24h.rawValue, title: "Wait 24h More", options: .authenticationRequired),
            UNNotificationAction(identifier: CoolOffNotificationAction.reviewInApp.rawValue, title: "Review", options: .foreground)
        ]
        #if os(iOS)
        return UNNotificationCategory(identifier: CoolOffNotificationAction.categoryIdentifier, actions: actions, intentIdentifiers: [],
                                      hiddenPreviewsBodyPlaceholder: "Something is ready to review.")
        #else
        return UNNotificationCategory(identifier: CoolOffNotificationAction.categoryIdentifier, actions: actions, intentIdentifiers: [])
        #endif
    }

    /// Nil when the response isn’t about a cool-off item. A plain tap counts as review; a dismissal is nil.
    nonisolated static func action(for actionIdentifier: String, userInfo: [AnyHashable: Any]) -> (action: CoolOffNotificationAction, itemID: UUID)? {
        guard let raw = userInfo[CoolOffNotificationAction.itemKey] as? String, let id = UUID(uuidString: raw) else { return nil }
        if actionIdentifier == UNNotificationDefaultActionIdentifier { return (.reviewInApp, id) }
        return CoolOffNotificationAction(rawValue: actionIdentifier).map { ($0, id) }
    }

    // MARK: When it says it

    /// From 22:00 to 08:59 it waits for 09:00.
    nonisolated static func clampedNotificationDate(for unlockAt: Date, calendar: Calendar) -> Date {
        let hour = calendar.component(.hour, from: unlockAt)
        guard hour >= 22 || hour < 9 else { return unlockAt }
        let today = calendar.startOfDay(for: unlockAt)
        let day = hour < 9 ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? unlockAt
    }

    /// Always Gregorian: the components in a trigger mean something else in, say, the Buddhist calendar.
    nonisolated static func localCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// The time zone is pinned, so the reminder is one fixed moment. Left out, 14:00 would mean 14:00 wherever the phone
    /// is, and flying east would announce a pause that isn’t over. `refresh` works out quiet hours anew after a trip.
    private func trigger(at date: Date) -> UNCalendarNotificationTrigger {
        let calendar = calendar()
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        parts.calendar = calendar
        parts.timeZone = calendar.timeZone
        return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }

    // MARK: Scheduling

    func schedule(_ reminder: CoolOffReminder, mayAsk: Bool) async {
        await inTurn { [self] turn in
            guard !isCancelled(reminder.notificationIdentifier, since: turn) else { return }
            let isAllowed = await isAllowed(mayAsk: mayAsk)
            let pending = await center.pendingReminders(CoolOffReminder.prefix), delivered = await center.deliveredReminders(CoolOffReminder.prefix)
            await place(reminder, pending: pending, delivered: delivered, isAllowed: isAllowed, turn: turn)
        }
    }

    func cancel(_ identifiers: [String]) {
        let ours = identifiers.filter { $0.hasPrefix(CoolOffReminder.prefix) }
        turn += 1
        for id in ours { cancelledAt[id] = turn }
        center.removePending(ours)
        center.removeDelivered(ours)
    }

    func refresh(_ reminders: [CoolOffReminder]) async {
        await inTurn { [self] turn in
            let isAllowed = await isAllowed(mayAsk: false)
            let pending = await center.pendingReminders(CoolOffReminder.prefix), delivered = await center.deliveredReminders(CoolOffReminder.prefix)
            let wanted = Set(reminders.map(\.notificationIdentifier))
            center.removePending(pending.map(\.identifier).filter { !wanted.contains($0) })
            center.removeDelivered(delivered.map(\.identifier).filter { !wanted.contains($0) })
            for reminder in reminders { await place(reminder, pending: pending, delivered: delivered, isAllowed: isAllowed, turn: turn) }
        }
    }

    /// One at a time and in the order asked, so an older version of a reminder never lands on top of a newer one.
    private func inTurn(_ work: @escaping @MainActor (Int) async -> Void) async {
        turn += 1
        let mine = turn, previous = last
        let task = Task { await previous?.value; await work(mine) }
        last = task
        await task.value
    }

    private func isCancelled(_ identifier: String, since turn: Int) -> Bool { cancelledAt[identifier, default: 0] > turn }

    private func isAllowed(mayAsk: Bool) async -> Bool {
        var status = await center.authorizationStatus()
        if status == .notDetermined, mayAsk {
            await center.askPermission()
            status = await center.authorizationStatus()
        }
        return status != .notDetermined && status != .denied
    }

    /// A pause that ended before anything was scheduled here gets no reminder: the app is open and already shows it as
    /// ready, and another device may have announced it. That also keeps a delivered reminder from coming back.
    private func place(_ reminder: CoolOffReminder, pending: [UNNotificationRequest], delivered: [DeliveredReminder], isAllowed: Bool, turn: Int) async {
        let id = reminder.notificationIdentifier
        guard id.hasPrefix(CoolOffReminder.prefix), !isCancelled(id, since: turn) else { return }
        let isHidden = defaults.bool(forKey: AppLock.storageKey) || defaults.bool(forKey: PrivacyMode.storageKey)
        let content = Self.notificationContent(for: reminder, isPrivacyModeEnabled: isHidden)

        // On show from before the pause was extended, or naming something that is private now. Posting it again would make a sound.
        if let shown = delivered.first(where: { $0.identifier == id }), shown.date < reminder.unlockAt.addingTimeInterval(-1) || (isHidden && shown.body != content.body) {
            center.removeDelivered([id])
        }

        let now = now(), old = pending.first { $0.identifier == id }
        let oldDate = (old?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
        guard isAllowed else { return center.removePending([id]) }
        guard reminder.unlockAt > now || old != nil else { return }
        // A trigger has whole seconds. Rounded up, because the pause has to be over when it fires.
        let ideal = Self.clampedNotificationDate(for: reminder.unlockAt, calendar: calendar())
        let wholeSecond = Date(timeIntervalSinceReferenceDate: ideal.timeIntervalSinceReferenceDate.rounded(.up))
        // Already past after a trip, though still pending: it keeps the time it had.
        guard let date = wholeSecond > now ? wholeSecond : oldDate, date > now else { return center.removePending([id]) }
        if let old, oldDate == date, old.content.title == content.title, old.content.body == content.body { return }

        do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger(at: date))) } catch {
            // The old text may be private by now.
            return center.removePending([id])
        }
        if isCancelled(id, since: turn) { center.removePending([id]) }
    }
}

/// What the schedulers need from the notification centre, so tests can decide what happens in between.
@MainActor
protocol ReminderCenter {
    func authorizationStatus() async -> UNAuthorizationStatus
    func askPermission() async
    /// Only those whose identifier starts with `prefix`, like `deliveredReminders`.
    func pendingReminders(_ prefix: String) async -> [UNNotificationRequest]
    func deliveredReminders(_ prefix: String) async -> [DeliveredReminder]
    func add(_ request: UNNotificationRequest) async throws
    func removePending(_ identifiers: [String])
    func removeDelivered(_ identifiers: [String])
}

struct DeliveredReminder: Sendable {
    let identifier: String
    let date: Date
    let body: String
}

extension UNUserNotificationCenter: ReminderCenter {
    func authorizationStatus() async -> UNAuthorizationStatus { await notificationSettings().authorizationStatus }
    func askPermission() async { _ = try? await requestAuthorization(options: [.alert, .sound]) }
    func pendingReminders(_ prefix: String) async -> [UNNotificationRequest] {
        await pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }
    }
    func deliveredReminders(_ prefix: String) async -> [DeliveredReminder] {
        await deliveredNotifications().filter { $0.request.identifier.hasPrefix(prefix) }
            .map { DeliveredReminder(identifier: $0.request.identifier, date: $0.date, body: $0.request.content.body) }
    }
    func removePending(_ identifiers: [String]) {
        if !identifiers.isEmpty { removePendingNotificationRequests(withIdentifiers: identifiers) }
    }
    func removeDelivered(_ identifiers: [String]) {
        if !identifiers.isEmpty { removeDeliveredNotifications(withIdentifiers: identifiers) }
    }
}
