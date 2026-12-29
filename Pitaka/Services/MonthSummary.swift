import Foundation

/// What came in and went out across some ledger rows. Transfers, coin trades, loans and
/// balance adjustments move money around, so only their fees count.
struct LedgerTotals: Equatable {
    private(set) var income: Decimal = 0
    /// Includes `fees` and `bills`.
    private(set) var spent: Decimal = 0
    private(set) var fees: Decimal = 0
    /// Bill payments, without their fees.
    private(set) var bills: Decimal = 0
    private(set) var isEmpty = true

    /// With `accountIDs`, counts only what those accounts paid or received. A transfer arriving
    /// from elsewhere had its fee paid elsewhere.
    init(_ transactions: some Sequence<Transaction>, accountIDs: Set<UUID>? = nil) {
        for row in transactions {
            isEmpty = false
            if let accountIDs, row.account.map({ accountIDs.contains($0.id) }) != true { continue }
            if row.type == .income { income += row.ownAmount }
            if row.type.isSpending { spent += row.ownAmount }
            if row.type == .recurringBill { bills += row.amount }
            fees += row.feeInBase + (row.type == .fee ? row.amount : 0)
            spent += row.feeInBase
        }
    }

    var net: Decimal { income - spent }
    /// Share of income kept, in percent. Nil without income.
    var savingsRate: Decimal? { income > 0 ? net / income * 100 : nil }
}

/// `LedgerTotals` for one calendar month.
struct MonthSummary: Equatable {
    let month: Date
    let totals: LedgerTotals

    init(_ transactions: [Transaction], containing date: Date = .now, calendar: Calendar = .current) {
        month = date
        totals = LedgerTotals(transactions.inMonth(of: date, calendar: calendar))
    }

    var income: Decimal { totals.income }
    var spent: Decimal { totals.spent }
    var fees: Decimal { totals.fees }
    var isEmpty: Bool { totals.isEmpty }
}

extension Sequence<Transaction> {
    func inMonth(of date: Date, calendar: Calendar = .current) -> [Transaction] {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return [] }
        return filter { $0.date >= interval.start && $0.date < interval.end }
    }
}
