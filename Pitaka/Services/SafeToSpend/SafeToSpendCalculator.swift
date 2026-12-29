import Foundation

/// Spendable money, minus bills due before payday and an optional buffer, spread over the days left.
struct SafeToSpendCalculator: Sendable {
    /// The buffer's `@AppStorage` key. Stored with `DecimalStorage`.
    static let bufferKey = "safetyBuffer"

    var payday: PaydaySchedule
    var buffer: Decimal = 0
    var calendar = Calendar.current

    func snapshot(holdings: [SafeToSpendSnapshot.Holding], parked: [SafeToSpendSnapshot.Holding] = [], unpaid: [DueBill] = [],
                  paid: [SafeToSpendSnapshot.PaidBill] = [], now: Date = .now) -> SafeToSpendSnapshot {
        let next = payday.nextPayday(after: now, calendar: calendar)
        return SafeToSpendSnapshot(holdings: holdings, parked: parked, unpaid: unpaid.filter { $0.dueDate < next }, paid: paid, buffer: max(0, buffer),
                                   nextPayday: next, daysUntilPayday: payday.daysUntilPayday(from: now, calendar: calendar))
    }

    /// Reads the ledger. Coins aren't accounts, so they never count.
    @MainActor
    func snapshot(accounts: [Account], bills: [RecurringBill], rate: Decimal?, now: Date = .now) -> SafeToSpendSnapshot {
        let postable = accounts.postable
        func holdings(isSpendable: Bool) -> [SafeToSpendSnapshot.Holding] {
            postable.filter { $0.isSpendable == isSpendable }.map { .init(id: $0.id, name: $0.name, balance: $0.balance) }
        }
        let start = payday.currentPayday(on: now, calendar: calendar)
        let lastDay = calendar.date(byAdding: .day, value: -1, to: payday.nextPayday(after: now, calendar: calendar)) ?? now
        let paid = bills.filter(\.isActive).flatMap { bill in
            let keys = bill.paidPeriodKeys
            return bill.schedule.occurrences(from: start, through: lastDay).filter { keys.contains($0.periodKey) }.map {
                SafeToSpendSnapshot.PaidBill(id: "\(bill.id)-\($0.periodKey)", name: bill.name, badge: bill.badge, dueDate: $0.dueDate)
            }
        }
        return snapshot(holdings: holdings(isSpendable: true), parked: holdings(isSpendable: false),
                        unpaid: DueBill.unpaid(bills, through: lastDay, rate: rate, now: now, calendar: calendar),
                        paid: paid.sorted { ($0.dueDate, $0.name) < ($1.dueDate, $1.name) }, now: now)
    }
}
