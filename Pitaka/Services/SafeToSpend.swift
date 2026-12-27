import Foundation

/// One unpaid due date of a bill.
struct DueBill: Identifiable, Equatable {
    let id: String
    let billID: UUID
    let occurrence: BillSchedule.Occurrence
    let name: String
    let badge: BillBadge
    let accountName: String?
    /// Due today or earlier, so it can be logged.
    let isDue: Bool
    let isOverdue: Bool
    /// The bill's oldest unpaid date. Only this one can be skipped.
    let isOldest: Bool
    /// As billed, e.g. $20.
    let amount: Decimal
    let currencyCode: String
    /// Nil for a dollar bill while there is no exchange rate.
    let amountInBase: Decimal?

    var dueDate: Date { occurrence.dueDate }

    /// Unpaid due dates up to and including the day of `end`, overdue ones first.
    @MainActor
    static func unpaid(_ bills: [RecurringBill], through end: Date, rate: Decimal?, now: Date = .now, calendar: Calendar = .current) -> [DueBill] {
        let today = calendar.startOfDay(for: now)
        return bills.filter(\.isActive).flatMap { bill in
            let unpaid = bill.unpaidOccurrences(through: end)
            return unpaid.map {
                DueBill(id: "\(bill.id)-\($0.periodKey)", billID: bill.id, occurrence: $0, name: bill.name, badge: bill.badge,
                        accountName: bill.payableAccount?.name, isDue: $0.dueDate <= today, isOverdue: $0.dueDate < today, isOldest: $0 == unpaid.first,
                        amount: bill.amount, currencyCode: bill.currencyCode, amountInBase: bill.amountInBase(usdRate: rate))
            }
        }
        .sorted { ($0.dueDate, $0.name) < ($1.dueDate, $1.name) }
    }
}

extension RecurringBill {
    /// Checks logged rows as well as the marker, so a paid bill is never reserved again.
    func unpaidOccurrences(through end: Date) -> [BillSchedule.Occurrence] {
        let paid = paidPeriodKeys
        return schedule.unlogged(since: lastLoggedPeriodKey, through: end).filter { !paid.contains($0.periodKey) }
    }
}

/// Money in spendable accounts, minus every bill still unpaid through the end of this month.
/// Overdue bills count too, whichever month they are from.
struct SafeToSpend: Equatable {
    let spendable: Decimal
    let bills: [DueBill]

    @MainActor
    init(accounts: [Account], bills: [RecurringBill], rate: Decimal?, now: Date = .now, calendar: Calendar = .current) {
        spendable = accounts.filter { !$0.isPocket }.reduce(0) { $0 + $1.spendableBalance }
        let monthEnd = calendar.dateInterval(of: .month, for: now)?.end.addingTimeInterval(-1) ?? now
        self.bills = DueBill.unpaid(bills, through: monthEnd, rate: rate, now: now, calendar: calendar)
    }

    var reserved: Decimal { bills.reduce(0) { $0 + ($1.amountInBase ?? 0) } }
    var amount: Decimal { spendable - reserved }
    /// Bills left out because there is no exchange rate for them yet.
    var uncounted: [DueBill] { bills.filter { $0.amountInBase == nil } }
}
