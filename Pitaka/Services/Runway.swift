import Foundation

/// How long the money you can spend would last at your recent pace, if nothing more came in.
struct Runway: Equatable {
    /// Average spent in a month, bills and fees included.
    let monthlySpending: Decimal
    /// Nil when nothing was spent in those months.
    let months: Decimal?
    let monthsCounted: Int

    /// Averages up to three full calendar months. Nil until there is one: a month that is only partly
    /// recorded would make the money seem to last longer.
    init?(_ transactions: [Transaction], spendable: Decimal, now: Date = .now, calendar: Calendar = .current) {
        guard let first = transactions.map(\.date).min(), let thisMonth = calendar.dateInterval(of: .month, for: now)?.start else { return nil }
        var spent: Decimal = 0, counted = 0
        for back in 1...3 {
            guard let month = calendar.date(byAdding: .month, value: -back, to: thisMonth), month >= calendar.startOfDay(for: first) else { break }
            spent += LedgerTotals(transactions.inMonth(of: month, calendar: calendar)).spent
            counted += 1
        }
        guard counted > 0 else { return nil }
        monthsCounted = counted
        monthlySpending = spent / Decimal(counted)
        months = spent > 0 ? max(0, spendable) / monthlySpending : nil
    }
}
