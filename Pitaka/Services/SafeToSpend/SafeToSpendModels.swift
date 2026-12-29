import Foundation

/// How safe to spend was worked out on one day, in the base currency. Every total derives from the lists.
struct SafeToSpendSnapshot: Equatable, Sendable {
    struct Holding: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let balance: Decimal
    }
    /// A bill already paid since the last payday. Its money has left the account, so it isn't subtracted.
    struct PaidBill: Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let badge: BillBadge
        let dueDate: Date
    }
    enum Status: Equatable, Sendable { case healthy, tight, shortfall }
    /// What the money runs out on.
    enum Shortage: Equatable, Sendable { case bills, buffer, balance }

    let holdings: [Holding]
    /// Money left alone, such as savings pockets.
    let parked: [Holding]
    /// Due before payday, or overdue.
    let unpaid: [DueBill]
    let paid: [PaidBill]
    /// Kept untouched. Zero when not used.
    let buffer: Decimal
    let nextPayday: Date
    let daysUntilPayday: Int
    /// Only imagined, by `simulatePurchase`.
    private(set) var purchase: Decimal = 0

    var spendablePool: Decimal { holdings.reduce(0) { $0 + $1.balance } - purchase }
    var unpaidBills: Decimal { unpaid.reduce(0) { $0 + ($1.amountInBase ?? 0) } }
    /// Bills left out because there is no exchange rate for them yet.
    var uncounted: [DueBill] { unpaid.filter { $0.amountInBase == nil } }
    var safePool: Decimal { spendablePool - unpaidBills - buffer }

    var exactPace: Decimal { max(0, safePool) / Decimal(max(1, daysUntilPayday)) }
    /// Whole units, rounded down: spending this much every day never runs over.
    var dailyPace: Decimal { exactPace.rounded(.down) }
    var shortfall: Decimal { max(0, -safePool) }

    var status: Status {
        if safePool <= 0 { return .shortfall }
        return dailyPace < AppDefaults.tightDailyPace ? .tight : .healthy
    }
    var shortage: Shortage? {
        if shortfall == 0 { return nil }
        if spendablePool < 0 { return .balance }
        return spendablePool < unpaidBills ? .bills : .buffer
    }

    /// The same day if this were bought now. Changes nothing.
    func simulatePurchase(_ amount: Decimal) -> SafeToSpendSnapshot {
        var result = self
        result.purchase += amount
        return result
    }
}

extension Decimal {
    /// To a whole number, or to `digits` decimals.
    func rounded(_ mode: NSDecimalNumber.RoundingMode, digits: Int = 0) -> Decimal {
        var value = self, result = Decimal()
        NSDecimalRound(&result, &value, digits, mode)
        return result
    }
}
