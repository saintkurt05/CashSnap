import Foundation

/// What is left at the end of each day at a daily amount, paying each bill and debt on its day. Below zero is what would be missing.
struct MoneyTimeline: Equatable, Sendable {
    struct Day: Equatable, Identifiable, Sendable {
        let date: Date
        /// Paid this day. Overdue ones are paid today.
        let dues: [MoneyForecast.Due]
        let left: Decimal
        var id: Date { date }
    }
    /// A calendar week, cut short at both ends of the timeline.
    struct Week: Equatable, Identifiable, Sendable {
        let days: [Day]
        var id: Date { days[0].date }
        var start: Date { days[0].date }
        var end: Date { days[days.count - 1].date }
        var left: Decimal { days[days.count - 1].left }
        var dues: [MoneyForecast.Due] { days.flatMap(\.dues) }
        var totalDue: Decimal { dues.reduce(0) { $0 + $1.amount } }
    }

    /// Never empty.
    let days: [Day]
    let weeks: [Week]

    /// The first day there isn't enough for.
    var firstShortDay: Day? { days.first { $0.left < 0 } }
    /// The week with the most to pay, the earliest if two match. Nil unless there are two weeks to compare.
    var heaviestWeek: Week? {
        let busy = weeks.filter { $0.totalDue > 0 }
        guard busy.count > 1, let most = busy.map(\.totalDue).max() else { return nil }
        return busy.first { $0.totalDue == most }
    }
}

extension MoneyForecast {
    /// From today through `lastDay`, at most `limitInDays`. Goes on below zero.
    func timeline(spending daily: Decimal, through lastDay: Date) -> MoneyTimeline {
        let today = calendar.startOfDay(for: now), span = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: lastDay)).day ?? 0
        let paid = Dictionary(grouping: dues) { max(today, calendar.startOfDay(for: $0.date)) }
        var left = pool
        let days = (0...min(max(span, 0), Self.limitInDays - 1)).compactMap { offset -> MoneyTimeline.Day? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today).map(calendar.startOfDay) else { return nil }
            let due = (paid[date] ?? []).sorted { ($0.date, $0.name) < ($1.date, $1.name) }
            left -= due.reduce(0) { $0 + $1.amount } + daily
            return .init(date: date, dues: due, left: left)
        }
        let weeks = Dictionary(grouping: days) { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
        return MoneyTimeline(days: days, weeks: weeks.sorted { $0.key < $1.key }.map { .init(days: $0.value) })
    }
}
