import Foundation

/// One quiet morning reminder: what is due that day, and what is due 3 days later. Never holds an amount.
struct DueReminder: Equatable, Sendable {
    /// The `@AppStorage` key. Off until chosen, and each device decides for itself, so two don't both ring.
    static let storageKey = "dueReminders"
    /// Every pending request that starts with this is ours.
    static let prefix = "due-"
    static let leadDays = 3
    static let hour = 9
    /// iOS keeps only 64 pending notifications for an app, and cool-off reminders need room too.
    static let limit = 30
    static let horizonDays = 60
    /// Holds the screen to open in the notification's `userInfo`.
    static let screenKey = "dueReminder"

    struct Item: Hashable, Sendable {
        let name: String
        var isDebt = false
    }

    /// Start of the day it appears on.
    let day: Date
    var today: [Item] = []
    var soon: [Item] = []
    let calendar: Calendar

    var identifier: String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return Self.prefix + [parts.year, parts.month, parts.day].map { String($0 ?? 0) }.joined(separator: "-")
    }
    /// 9:00 wherever the phone is: a due date is a day, not a moment.
    var dateComponents: DateComponents {
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = Self.hour
        return parts
    }
    var screen: AppNavigation.Screen { (today + soon).allSatisfy(\.isDebt) ? .accounts : .bills }

    // MARK: What it says

    private static let soonTitle = "Due in \(leadDays) days"

    var title: String { today.isEmpty ? Self.soonTitle : "Due today" }

    /// `isHidden` leaves out names, for when balances are hidden or the app lock is on.
    func body(isHidden: Bool) -> String {
        guard !today.isEmpty, !soon.isEmpty else { return Self.list(today + soon, isHidden: isHidden) }
        return "\(Self.list(today, isHidden: isHidden)). \(Self.soonTitle): \(Self.list(soon, isHidden: isHidden))"
    }

    private static func list(_ items: [Item], isHidden: Bool) -> String {
        if isHidden { return items.count == 1 ? "1 payment" : "\(items.count) payments" }
        var names = items.map { $0.isDebt ? "what you owe \(shortened($0.name))" : shortened($0.name) }
        if names.count > 4 { names = names.prefix(3) + ["\(names.count - 3) more"] }
        let text = names.formatted(.list(type: .and))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func shortened(_ name: String) -> String {
        let line = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 30 ? line.prefix(29).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    // MARK: Which days

    /// Reminders still to come for unpaid bills and for debts you owe that have a date. Oldest first.
    @MainActor
    static func upcoming(bills: [RecurringBill], people: [DebtPerson], now: Date = .now, timeZone: TimeZone = .current) -> [DueReminder] {
        // Gregorian whatever the phone is set to, like the trigger that is made from it.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        // Once this morning's has been shown, or would have been, the next is tomorrow's.
        let isTodayOver = calendar.component(.hour, from: now) >= hour
        guard let first = calendar.date(byAdding: .day, value: isTodayOver ? 1 : 0, to: today),
              let last = calendar.date(byAdding: .day, value: horizonDays, to: today) else { return [] }

        var due = DueBill.unpaid(bills, through: last, rate: nil, now: now, calendar: calendar).map { (Item(name: $0.name), $0.dueDate) }
        due += people.flatMap { person in
            person.open(.iOwe).filter { $0.remainingAmount > 0 }.compactMap { entry in
                entry.promisedDueDate.map { (Item(name: person.displayName, isDebt: true), $0) }
            }
        }

        var days: [Date: DueReminder] = [:]
        func add(_ item: Item, to list: WritableKeyPath<DueReminder, [Item]>, on day: Date?) {
            guard let day = day.map(calendar.startOfDay), day >= first, day <= last else { return }
            var reminder = days[day] ?? DueReminder(day: day, calendar: calendar)
            // Two debts to one person on one day are one payment to remember.
            if !item.isDebt || !reminder[keyPath: list].contains(item) { reminder[keyPath: list].append(item) }
            days[day] = reminder
        }
        for (item, date) in due.sorted(by: { ($0.1, $0.0.name) < ($1.1, $1.0.name) }) {
            add(item, to: \.today, on: date)
            add(item, to: \.soon, on: calendar.date(byAdding: .day, value: -leadDays, to: calendar.startOfDay(for: date)))
        }
        return Array(days.values.sorted { $0.day < $1.day }.prefix(limit))
    }
}
