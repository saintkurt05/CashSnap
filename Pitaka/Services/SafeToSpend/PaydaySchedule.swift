import Foundation

/// When salary arrives. Pure date maths, in whole days.
enum PaydaySchedule: Hashable, Sendable {
    /// The 15th and 30th, as most Philippine employers pay.
    case kinsenas
    /// 1 to 31. Shorter months use their last day, so 31 means the last day of every month.
    case monthly(day: Int)
    /// Every 14 days, counted both ways from any one payday.
    case biweekly(anchor: Date)

    /// The first payday after today. On payday itself this is already the following one.
    func nextPayday(after now: Date, calendar: Calendar = .current) -> Date { paydays(around: now, calendar).next }

    /// The payday this stretch began on: today, or the last one before it.
    func currentPayday(on now: Date, calendar: Calendar = .current) -> Date { paydays(around: now, calendar).current }

    /// Days the money must last, today included. Never less than 1.
    func daysUntilPayday(from now: Date, calendar: Calendar = .current) -> Int {
        let calendar = Self.gregorian(calendar)
        return max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: nextPayday(after: now, calendar: calendar)).day ?? 1)
    }

    private func paydays(around now: Date, _ calendar: Calendar) -> (current: Date, next: Date) {
        let calendar = Self.gregorian(calendar), today = calendar.startOfDay(for: now)
        let days: [Int]
        switch self {
        case .kinsenas: days = [15, 30]
        case let .monthly(day): days = [min(max(day, 1), 31)]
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

/// Text, so it can live in `@AppStorage`: "kinsenas", "monthly-31" or "biweekly-2026-12-18".
extension PaydaySchedule: RawRepresentable {
    static let storageKey = "paydaySchedule"

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "-").map(String.init), numbers = parts.dropFirst().compactMap { Int($0) }
        switch (parts.first, numbers.count) {
        case ("kinsenas", 0): self = .kinsenas
        case ("monthly", 1) where (1...31).contains(numbers[0]): self = .monthly(day: numbers[0])
        case ("biweekly", 3):
            guard let anchor = Self.gregorian(.current).date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])) else { return nil }
            self = .biweekly(anchor: anchor)
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case .kinsenas: return "kinsenas"
        case let .monthly(day): return "monthly-\(day)"
        case let .biweekly(anchor):
            let day = Self.gregorian(.current).dateComponents([.year, .month, .day], from: anchor)
            return "biweekly-\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
        }
    }
}
