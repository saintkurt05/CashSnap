import Foundation

/// How long today's money lasts at a daily amount, paying each bill and debt on its day. Counts on nothing coming in.
struct MoneyForecast: Equatable, Sendable {
    struct Due: Equatable, Sendable {
        let name: String
        let date: Date
        let amount: Decimal
        /// Something you owe a person, not a bill.
        var isDebt = false
    }
    enum Outcome: Equatable, Sendable {
        /// Enough through this day. `stoppedBy` is the bill or debt that can't be paid the day after, or nil when the money simply runs out.
        case lasts(through: Date, days: Int, stoppedBy: String?)
        /// Still going after `limitInDays`.
        case beyond(Date)
        /// Not enough for today, or for what is already due.
        case notEvenToday(stoppedBy: String?)
    }

    /// The `@AppStorage` key of the daily amount to try. Stored with `DecimalStorage`, on this device only.
    static let dailyAmountKey = "forecastDailyAmount"
    static let limitInDays = 730

    /// Spendable money, less the buffer and what is set aside for goals.
    let pool: Decimal
    let dues: [Due]
    /// Dollar bills left out because there is no exchange rate yet.
    var uncounted: [String] = []
    var now = Date.now
    var calendar = Calendar.current

    func outcome(spending daily: Decimal) -> Outcome {
        let today = calendar.startOfDay(for: now)
        // Overdue ones are paid first, today.
        var waiting = dues.map { (day: max(today, calendar.startOfDay(for: $0.date)), due: $0) }.sorted { ($0.day, $0.due.name) < ($1.day, $1.due.name) }[...]
        var left = pool, last: Date?
        func stop(_ days: Int, _ name: String?) -> Outcome { last.map { .lasts(through: $0, days: days, stoppedBy: name) } ?? .notEvenToday(stoppedBy: name) }
        for offset in 0..<Self.limitInDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { break }
            while let next = waiting.first, next.day <= day {
                waiting.removeFirst()
                left -= next.due.amount
                if left < 0 { return stop(offset, next.due.name) }
            }
            left -= daily
            if left < 0 { return stop(offset, nil) }
            last = day
        }
        return .beyond(last ?? today)
    }
}

extension SafeToSpendCalculator {
    /// Reads the ledger as far ahead as a forecast goes, whatever the payday.
    @MainActor
    func forecast(accounts: [Account], bills: [RecurringBill], people: [DebtPerson], rate: Decimal?, now: Date = .now) -> MoneyForecast {
        let end = calendar.date(byAdding: .day, value: MoneyForecast.limitInDays, to: now) ?? now
        let unpaid = DueBill.unpaid(bills, through: end, rate: rate, now: now, calendar: calendar)
        let debts = SafeToSpendSnapshot.Debt.unpaid(people, now: now, calendar: calendar)
        let dues = unpaid.compactMap { bill in bill.amountInBase.map { MoneyForecast.Due(name: bill.name, date: bill.dueDate, amount: $0) } }
            + debts.compactMap { debt in debt.dueDate.map { MoneyForecast.Due(name: debt.personName, date: $0, amount: debt.amount, isDebt: true) } }
        let uncounted = unpaid.filter { $0.amountInBase == nil }.map(\.name)
        return MoneyForecast(pool: accounts.postable.filter(\.isSpendable).reduce(0) { $0 + $1.balance } - max(0, buffer) - max(0, setAside), dues: dues,
                             uncounted: Array(Set(uncounted)).sorted(), now: now, calendar: calendar)
    }
}
