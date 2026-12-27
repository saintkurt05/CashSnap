import Foundation

/// Pure date maths for recurring bills: when they fall due, and which period each date belongs to.
///
/// Period keys are what stop a bill being logged twice: "2026-12" monthly, "2026" yearly,
/// "2026-W52" weekly. Keys of the same cycle sort in date order.
struct BillSchedule: Equatable, Sendable {
    struct Occurrence: Equatable, Identifiable, Sendable {
        /// Start of the due day.
        var dueDate: Date
        var periodKey: String
        var id: String { periodKey }
    }

    var cycle: BillingCycle
    var dueDay: Int
    var startDate: Date
    var timeZone = TimeZone.current

    /// Every occurrence due from the day of `start` through the day of `end`, both included.
    /// Nothing falls before `startDate`.
    func occurrences(from start: Date, through end: Date) -> [Occurrence] {
        let first = calendar.startOfDay(for: max(start, startDate))
        let last = calendar.startOfDay(for: end)
        guard first <= last else { return [] }

        var result: [Occurrence] = []
        var step = 0
        // Some clocks skip midnight, so a start date there begins at 1:00 and would push every later due date past midnight.
        while let due = dueDate(step: step, from: first).map(calendar.startOfDay), due <= last {
            if due >= first { result.append(Occurrence(dueDate: due, periodKey: periodKey(for: due))) }
            step += 1
        }
        return result
    }

    /// Occurrences due by `date` that come after the last logged period.
    func unlogged(since lastLoggedPeriodKey: String?, through date: Date) -> [Occurrence] {
        occurrences(from: startDate, through: date).filter { $0.periodKey > lastLoggedPeriodKey ?? "" }
    }

    func periodKey(for date: Date) -> String {
        switch cycle {
        case .monthly:
            let parts = calendar.dateComponents([.year, .month], from: date)
            return "\(pad(parts.year ?? 0, 4))-\(pad(parts.month ?? 0, 2))"
        case .yearly:
            return pad(calendar.component(.year, from: date), 4)
        case .weekly:
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = timeZone
            let parts = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return "\(pad(parts.yearForWeekOfYear ?? 0, 4))-W\(pad(parts.weekOfYear ?? 0, 2))"
        }
    }

    // MARK: Private

    /// Gregorian whatever the phone is set to, so keys stay stable.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// The due date `step` periods after the period containing `date`. May fall before `date`.
    private func dueDate(step: Int, from date: Date) -> Date? {
        switch cycle {
        case .weekly:
            let anchor = calendar.startOfDay(for: startDate)
            let days = calendar.dateComponents([.day], from: anchor, to: date).day ?? 0
            return calendar.date(byAdding: .day, value: (days / 7 + step) * 7, to: anchor)
        case .monthly:
            guard let month = calendar.dateInterval(of: .month, for: date)?.start else { return nil }
            return calendar.date(byAdding: .month, value: step, to: month).flatMap(dayInMonth)
        case .yearly:
            let year = calendar.component(.year, from: date) + step
            let month = calendar.component(.month, from: startDate)
            return calendar.date(from: DateComponents(year: year, month: month, day: 1)).flatMap(dayInMonth)
        }
    }

    /// Day 31 becomes the 30th, 29th or 28th in shorter months.
    private func dayInMonth(_ month: Date) -> Date? {
        let length = calendar.range(of: .day, in: .month, for: month)?.count ?? 28
        return calendar.date(byAdding: .day, value: min(max(dueDay, 1), length) - 1, to: month)
    }

    private func pad(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }
}

extension RecurringBill {
    var schedule: BillSchedule { BillSchedule(cycle: billingCycle, dueDay: dueDay, startDate: startDate) }
}
