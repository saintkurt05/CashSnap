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
    /// Something you owe a person and haven't paid back.
    struct Debt: Equatable, Identifiable, Sendable {
        let id: UUID
        let personName: String
        let title: String
        /// What is left of it.
        let amount: Decimal
        /// Nil when no date was agreed.
        let dueDate: Date?
        let isOverdue: Bool

        /// Soonest first, then those without a date.
        @MainActor
        static func unpaid(_ people: [DebtPerson], now: Date = .now, calendar: Calendar = .current) -> [Debt] {
            people.flatMap { person in
                person.open(.iOwe).filter { $0.remainingAmount > 0 }.map {
                    Debt(id: $0.id, personName: person.displayName, title: $0.title, amount: $0.remainingAmount, dueDate: $0.promisedDueDate,
                         isOverdue: $0.daysOverdue(now: now, calendar: calendar) != nil)
                }
            }
            .sorted { ($0.dueDate ?? .distantFuture, $0.personName) < ($1.dueDate ?? .distantFuture, $1.personName) }
        }
    }
    enum Status: Equatable, Sendable { case healthy, tight, shortfall }
    /// What the money runs out on.
    enum Shortage: Equatable, Sendable { case bills, buffer, goals, balance }

    let holdings: [Holding]
    /// Money left alone, such as savings pockets.
    let parked: [Holding]
    /// Due before payday, or overdue.
    let unpaid: [DueBill]
    let paid: [PaidBill]
    /// Kept untouched. Zero when not used.
    let buffer: Decimal
    /// Held back for savings goals. Still in the accounts.
    var setAside: Decimal = 0
    /// The first day not covered: payday, or the day after the one chosen when `isPayday` is false.
    let nextPayday: Date
    let daysUntilPayday: Int
    var isPayday = true
    /// Debts to pay back by then, or overdue.
    var debts: [Debt] = []
    /// Not subtracted, because nobody knows when they're due.
    var undatedDebts: [Debt] = []
    var calendar = Calendar.current
    /// Only imagined, by `simulatePurchase`.
    private(set) var purchase: Decimal = 0

    var spendablePool: Decimal { holdings.reduce(0) { $0 + $1.balance } - purchase }
    var unpaidBills: Decimal { unpaid.reduce(0) { $0 + ($1.amountInBase ?? 0) } }
    /// Bills left out because there is no exchange rate for them yet.
    var uncounted: [DueBill] { unpaid.filter { $0.amountInBase == nil } }
    var owed: Decimal { debts.reduce(0) { $0 + $1.amount } }
    var safePool: Decimal { spendablePool - unpaidBills - owed - buffer - setAside }
    /// The last day covered.
    var lastDay: Date { calendar.date(byAdding: .day, value: -1, to: nextPayday) ?? nextPayday }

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
        // Without the goals there would be enough, so taking some of it back is the way out.
        if setAside >= shortfall { return .goals }
        return spendablePool < unpaidBills + owed ? .bills : .buffer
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
