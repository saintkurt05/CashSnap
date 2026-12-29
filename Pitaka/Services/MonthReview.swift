import Foundation

/// One calendar month looked back on: totals, where most of the money went, and which months are next to it.
struct MonthReview: Equatable {
    /// One line of the spending ranking.
    struct Share: Identifiable, Equatable {
        let id: String
        let name: String
        let symbolName: String
        let amount: Decimal
        /// Percent of everything spent that month, fees included.
        let percent: Decimal
    }

    /// Last month's review is offered through this day of the new month.
    static let lookBackDays = 7

    /// The first moment of the month.
    let month: Date
    let totals: LedgerTotals
    /// The three largest. Bill payments are one line, and fees are only in `totals.fees`.
    let topCategories: [Share]
    /// Nil when nothing was logged before this month.
    let previousMonth: Date?
    /// Nil from the current month on.
    let nextMonth: Date?

    init(_ transactions: [Transaction], month date: Date, now: Date = .now, calendar: Calendar = .current) {
        let start = Self.start(of: date, calendar)
        let rows = transactions.inMonth(of: date, calendar: calendar)
        let totals = LedgerTotals(rows)
        month = start
        self.totals = totals
        topCategories = Self.ranking(rows, totals: totals)
        previousMonth = transactions.contains { $0.date < start } ? calendar.date(byAdding: .month, value: -1, to: start) : nil
        nextMonth = start < Self.start(of: now, calendar) ? calendar.date(byAdding: .month, value: 1, to: start) : nil
    }

    /// Last month during the first days of a new one, if anything was logged in it. Otherwise this month.
    static func suggestedMonth(_ transactions: [Transaction], now: Date = .now, calendar: Calendar = .current) -> Date {
        let current = start(of: now, calendar)
        guard calendar.component(.day, from: now) <= lookBackDays, let last = calendar.date(byAdding: .month, value: -1, to: current),
              !transactions.inMonth(of: last, calendar: calendar).isEmpty else { return current }
        return last
    }

    private static func start(of date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private static func ranking(_ rows: [Transaction], totals: LedgerTotals) -> [Share] {
        guard totals.spent > 0 else { return [] }
        func share(_ id: String, _ name: String, _ symbolName: String, _ amount: Decimal) -> Share {
            Share(id: id, name: name, symbolName: symbolName, amount: amount, percent: amount / totals.spent * 100)
        }
        // A category that was removed from AppDefaults joins "Other", as does a row without one.
        let other = Category.find("other") ?? Category("other", "Other", symbol: "ellipsis.circle", kind: .expense)
        var amounts: [Category: Decimal] = [:]
        for row in rows where row.type == .expense { amounts[Category.find(row.categoryID) ?? other, default: 0] += row.ownAmount }
        let shares = amounts.map { share($0.key.id, $0.key.name, $0.key.symbolName, $0.value) }
            + [share("recurring-bills", "Bills", TransactionType.recurringBill.symbolName, totals.bills)]
        return Array(shares.filter { $0.amount > 0 }.sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }.prefix(3))
    }
}
