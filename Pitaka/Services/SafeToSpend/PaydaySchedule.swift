import Foundation

/// When money next arrives, or how long it has to last when nobody knows. Pure date maths, in whole days.
enum PaydaySchedule: Hashable, Sendable {
    /// The 15th and 30th, as most Philippine employers pay.
    case kinsenas
    /// 1 to 31. Shorter months use their last day, so 31 means the last day of every month.
    case monthly(day: Int)
    /// Every 14 days, counted both ways from any one payday.
    case biweekly(anchor: Date)
    /// No fixed payday, as with a stipend: the money must last through this day. Once it has passed, through the end of the current month.
    case flexible(through: Date)

    var isPayday: Bool { if case .flexible = self { false } else { true } }

    /// The last day of the month `ahead` months from now. 0 is this month.
    static func endOfMonth(ahead: Int, from now: Date = .now, calendar: Calendar = .current) -> Date {
        let calendar = gregorian(calendar), start = calendar.dateInterval(of: .month, for: now)?.start ?? now
        return calendar.date(byAdding: DateComponents(month: ahead + 1, day: -1), to: start) ?? now
    }

    /// Three month ends to compare. A month with less than a week left is skipped.
    static func monthEnds(from now: Date = .now, calendar: Calendar = .current) -> [Date] {
        let thisMonth = endOfMonth(ahead: 0, from: now, calendar: calendar)
        let daysLeft = (calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: thisMonth)).day ?? 0) + 1
        let first = daysLeft >= 7 ? 0 : 1
        return (first..<first + 3).map { endOfMonth(ahead: $0, from: now, calendar: calendar) }
    }

    /// Ways to stretch money that just came in, soonest first: two weeks, a month, then the month ends. Today counts.
    static func stretches(from now: Date = .now, calendar: Calendar = .current) -> [(title: String, end: Date, isMonthEnd: Bool)] {
        let calendar = gregorian(calendar), today = calendar.startOfDay(for: now)
        let months = monthEnds(from: now, calendar: calendar).map { (title: "End of \($0.formatted(.dateTime.month(.wide)))", end: $0, isMonthEnd: true) }
        let spans = [("2 weeks", DateComponents(day: 13)), ("1 month", DateComponents(month: 1, day: -1))].compactMap { title, length in
            calendar.date(byAdding: length, to: today).map { (title: title, end: $0, isMonthEnd: false) }
        }
        return (spans.filter { span in !months.contains { calendar.isDate($0.end, inSameDayAs: span.end) } } + months).sorted { $0.end < $1.end }
    }

    /// The first payday after today. On payday itself this is already the following one.
    func nextPayday(after now: Date, calendar: Calendar = .current) -> Date { paydays(around: now, calendar).next }

    /// The payday this stretch began on: today, or the last one before it.
    func currentPayday(on now: Date, calendar: Calendar = .current) -> Date { paydays(around: now, calendar).current }

    /// Days the money must last, today included. Never less than 1.
    func daysUntilPayday(from now: Date, calendar: Calendar = .current) -> Int {
        let calendar = Self.gregorian(calendar)
        // From noon to noon: where clocks change at midnight, a day can start at 1:00.
        func noon(_ date: Date) -> Date { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date }
        return max(1, calendar.dateComponents([.day], from: noon(now), to: noon(nextPayday(after: now, calendar: calendar))).day ?? 1)
    }

    private func paydays(around now: Date, _ calendar: Calendar) -> (current: Date, next: Date) {
        let calendar = Self.gregorian(calendar), today = calendar.startOfDay(for: now)
        let days: [Int]
        switch self {
        case .kinsenas: days = [15, 30]
        case let .monthly(day): days = [min(max(day, 1), 31)]
        case let .flexible(through):
            let chosen = calendar.startOfDay(for: through)
            let last = chosen >= today ? chosen : Self.endOfMonth(ahead: 0, from: now, calendar: calendar)
            return (calendar.dateInterval(of: .month, for: today)?.start ?? today, calendar.date(byAdding: .day, value: 1, to: last).map(calendar.startOfDay) ?? today)
        case let .biweekly(anchor):
            let start = calendar.startOfDay(for: anchor)
            let elapsed = calendar.dateComponents([.day], from: start, to: today).day ?? 0
            // Rounds down for dates before the anchor too.
            let periods = (elapsed - (elapsed % 14 + 14) % 14) / 14
            func payday(_ period: Int) -> Date { calendar.date(byAdding: .day, value: period * 14, to: start).map(calendar.startOfDay) ?? today }
            return (payday(periods), payday(periods + 1))
        }
        let thisMonth = calendar.dateInterval(of: .month, for: today)?.start ?? today
        let candidates = (-1...1).flatMap { offset -> [Date] in
            guard let month = calendar.date(byAdding: .month, value: offset, to: thisMonth) else { return [] }
            let length = calendar.range(of: .day, in: .month, for: month)?.count ?? 28
            return days.compactMap { calendar.date(byAdding: .day, value: min($0, length) - 1, to: month).map(calendar.startOfDay) }
        }
        return (candidates.last { $0 <= today } ?? today, candidates.first { $0 > today } ?? today)
    }

    /// Paydays are Gregorian whatever calendar the phone shows.
    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

/// Text, so it can live in `@AppStorage`: "kinsenas", "monthly-31", "biweekly-2026-12-18" or "flexible-2027-01-31".
extension PaydaySchedule: RawRepresentable {
    static let storageKey = "paydaySchedule"

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "-").map(String.init), numbers = parts.dropFirst().compactMap { Int($0) }
        guard numbers.count == parts.count - 1 else { return nil }
        switch (parts.first, numbers.count) {
        case ("kinsenas", 0): self = .kinsenas
        case ("monthly", 1) where (1...31).contains(numbers[0]): self = .monthly(day: numbers[0])
        case ("biweekly", 3), ("flexible", 3):
            guard let day = Self.gregorian(.current).date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])),
                  Self.text(day) == numbers.map(String.init).joined(separator: "-") else { return nil }
            self = parts[0] == "flexible" ? .flexible(through: day) : .biweekly(anchor: day)
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case .kinsenas: return "kinsenas"
        case let .monthly(day): return "monthly-\(day)"
        case let .biweekly(anchor): return "biweekly-\(Self.text(anchor))"
        case let .flexible(through): return "flexible-\(Self.text(through))"
        }
    }
    private static func text(_ date: Date) -> String {
        let day = gregorian(.current).dateComponents([.year, .month, .day], from: date)
        return "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
    }
}
