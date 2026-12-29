import Foundation
import SwiftData
import Testing
@testable import Pitaka

private func gregorian(_ zone: String? = nil) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone.map { TimeZone(identifier: $0)! } ?? .current
    return calendar
}
/// For pure date maths. Bills in the ledger use the device's zone (`BillSchedule`), so those tests use `local`.
private let manila = gregorian("Asia/Manila")
private let local = gregorian()
private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0, in calendar: Calendar = manila) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))!
}
private func debt(_ name: String, _ amount: Decimal, due: Date?) -> SafeToSpendSnapshot.Debt {
    .init(id: UUID(), personName: name, title: "Loan", amount: amount, dueDate: due, isOverdue: false)
}
private func cash(_ amount: Decimal) -> [SafeToSpendSnapshot.Holding] { [.init(id: UUID(), name: "Cash", balance: amount)] }

@Suite struct FlexibleScheduleTests {
    @Test(arguments: [
        (date(2026, 12, 30, 10), date(2027, 1, 31), date(2027, 2, 1), 33),
        (date(2026, 12, 31, 23), date(2027, 1, 1), date(2027, 1, 2), 2),
        (date(2026, 12, 30), date(2027, 12, 31), date(2028, 1, 1), 367),
        (date(2028, 2, 28), date(2028, 3, 1), date(2028, 3, 2), 3),
        // Today, chosen earlier in the day than now.
        (date(2026, 12, 30, 23), date(2026, 12, 30, 9), date(2026, 12, 31), 1),
        // Already past, so through the end of this month.
        (date(2026, 12, 30), date(2026, 12, 29, 23), date(2027, 1, 1), 2),
        (date(2027, 1, 31), date(2027, 1, 30), date(2027, 2, 1), 1),
        (date(2027, 2, 10), date(2026, 12, 31), date(2027, 3, 1), 19),
        (date(2028, 2, 10), date(2026, 12, 31), date(2028, 3, 1), 20)
    ])
    func countsTheChosenDay(now: Date, through: Date, next: Date, days: Int) {
        let schedule = PaydaySchedule.flexible(through: through)
        #expect(schedule.nextPayday(after: now, calendar: manila) == next)
        #expect(schedule.daysUntilPayday(from: now, calendar: manila) == days)
        #expect(!schedule.isPayday)
    }

    @Test(arguments: [
        (date(2026, 12, 30, 10), 0, date(2026, 12, 31)), (date(2026, 12, 30, 10), 1, date(2027, 1, 31)),
        (date(2026, 12, 30, 10), 2, date(2027, 2, 28)), (date(2026, 12, 30, 10), 14, date(2028, 2, 29)),
        (date(2027, 1, 31, 23), 1, date(2027, 2, 28)), (date(2028, 1, 31), 1, date(2028, 2, 29))
    ])
    func monthsEndOnTheirOwnLastDay(now: Date, ahead: Int, expected: Date) {
        #expect(PaydaySchedule.endOfMonth(ahead: ahead, from: now, calendar: manila) == expected)
    }

    @Test func aDebtCountsAnyTimeOnTheLastDayButNotTheNext() {
        let debts = [debt("Late on the last day", 300, due: date(2027, 1, 31, 23)), debt("Next day", 500, due: date(2027, 2, 1))]
        let safe = SafeToSpendCalculator(payday: .flexible(through: date(2027, 1, 31, 9)), calendar: manila)
            .snapshot(holdings: cash(1_000), debts: debts, now: date(2026, 12, 30, 10))
        #expect(safe.debts.map(\.personName) == ["Late on the last day"] && safe.safePool == 700)
    }

    // MARK: Clock changes

    /// Clocks go forward in New York on 14 March 2027.
    @Test func theLastDayUsesTheCalculatorsCalendar() {
        let newYork = gregorian("America/New_York"), last = date(2027, 3, 14, in: newYork)
        let safe = SafeToSpendCalculator(payday: .flexible(through: last), calendar: newYork).snapshot(holdings: cash(1_000), now: date(2027, 3, 10, in: newYork))
        #expect(safe.daysUntilPayday == 5 && safe.dailyPace == 200)
        #expect(newYork.isDate(safe.lastDay, inSameDayAs: last))
    }

    /// In Cairo 30 April 2027 begins at 1:00, because its midnight is skipped.
    @Test func aLastDayWithoutAMidnightStillEndsAtMidnight() throws {
        let cairo = gregorian("Africa/Cairo"), last = date(2027, 4, 30, 12, in: cairo)
        try #require(cairo.component(.hour, from: cairo.startOfDay(for: last)) == 1)
        let safe = SafeToSpendCalculator(payday: .flexible(through: last), calendar: cairo)
            .snapshot(holdings: cash(1_000), debts: [debt("Next day", 500, due: date(2027, 5, 1, in: cairo))], now: date(2027, 4, 21, in: cairo))
        #expect(safe.daysUntilPayday == 10)
        #expect(safe.debts.isEmpty && safe.dailyPace == 100)
    }

    @Test func startingOnADayWithoutAMidnightLosesNoDay() throws {
        let cairo = gregorian("Africa/Cairo"), now = date(2027, 4, 30, 12, in: cairo)
        try #require(cairo.component(.hour, from: cairo.startOfDay(for: now)) == 1)
        #expect(PaydaySchedule.flexible(through: date(2027, 5, 31, in: cairo)).daysUntilPayday(from: now, calendar: cairo) == 32)
    }
}

@Suite struct MoneyForecastTests {
    typealias Due = MoneyForecast.Due
    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let pool: Decimal, daily: Decimal
        let dues: [Due]
        let expected: MoneyForecast.Outcome
        init(_ name: String, _ pool: Decimal, _ daily: Decimal, _ dues: [Due], _ expected: MoneyForecast.Outcome) {
            (testDescription, self.pool, self.daily, self.dues, self.expected) = (name, pool, daily, dues, expected)
        }
        init(_ name: String, _ pool: Decimal, _ daily: Decimal, _ expected: MoneyForecast.Outcome) { self.init(name, pool, daily, [], expected) }
    }

    @Test(arguments: [
        Case("exact last day", 1_000, 100, .lasts(through: date(2027, 1, 8), days: 10, stoppedBy: nil)),
        Case("a remainder is not a day", 1_099, 100, .lasts(through: date(2027, 1, 8), days: 10, stoppedBy: nil)),
        Case("cents add up", d("0.3"), d("0.1"), .lasts(through: date(2027, 1, 1), days: 3, stoppedBy: nil)),
        // 16 days cost 4,800. The 2,200 left after the debt lasts 7 more.
        Case("a due on the way", 10_000, 300, [Due(name: "Ana", date: date(2027, 1, 15), amount: 3_000)], .lasts(through: date(2027, 1, 21), days: 23, stoppedBy: nil)),
        // 11 days cost 2,200, which leaves 2,800.
        Case("a due too big", 5_000, 200, [Due(name: "Rent", date: date(2027, 1, 10, 23), amount: 3_000)], .lasts(through: date(2027, 1, 9), days: 11, stoppedBy: "Rent")),
        Case("the second due of a day", 1_000, 0, [Due(name: "B", date: date(2026, 12, 31, 1), amount: 600), Due(name: "A", date: date(2026, 12, 31, 5), amount: 600)],
             .lasts(through: date(2026, 12, 30), days: 1, stoppedBy: "B")),
        Case("overdue is paid today", 1_000, 100, [Due(name: "Load", date: date(2026, 12, 1), amount: 500)], .lasts(through: date(2027, 1, 3), days: 5, stoppedBy: nil)),
        Case("overdue is too much", 400, 100, [Due(name: "Load", date: date(2026, 12, 1), amount: 500)], .notEvenToday(stoppedBy: "Load")),
        Case("paid, but nothing to spend", 500, 100, [Due(name: "Load", date: date(2026, 12, 30, 23), amount: 450)], .notEvenToday(stoppedBy: nil)),
        Case("less than one day", 50, 100, .notEvenToday(stoppedBy: nil)),
        Case("below zero", -1, 0, .notEvenToday(stoppedBy: nil)),
        Case("nothing, spending nothing", 0, 0, .beyond(date(2028, 12, 28))),
        Case("a day short of the limit", 729, 1, .lasts(through: date(2028, 12, 27), days: 729, stoppedBy: nil)),
        Case("the limit", 730, 1, .beyond(date(2028, 12, 28)))
    ])
    func lastsUntil(_ c: Case) {
        #expect(MoneyForecast(pool: c.pool, dues: c.dues, now: date(2026, 12, 30, 10), calendar: manila).outcome(spending: c.daily) == c.expected)
    }

    @Test(arguments: ["America/New_York", "Africa/Cairo", "Asia/Manila"])
    func aClockChangeCostsNoDay(zone: String) {
        let calendar = gregorian(zone)
        // 10 March to 10 May is 62 days, past New York’s clock change and Cairo’s.
        let forecast = MoneyForecast(pool: 6_700, dues: [Due(name: "Load", date: date(2027, 4, 30, 12, in: calendar), amount: 500)], now: date(2027, 3, 10, 23, in: calendar), calendar: calendar)
        guard case let .lasts(through, days, nil) = forecast.outcome(spending: 100) else { Issue.record("Should run out"); return }
        #expect(days == 62 && calendar.isDate(through, inSameDayAs: date(2027, 5, 10, in: calendar)))
    }

    /// The pace leaves room for every due in the stretch, and what is paid by any one day is never more than all of
    /// them. So it holds whatever day they fall on, as long as the money covers them all.
    @Test(arguments: [date(2026, 12, 30), date(2027, 1, 31), date(2027, 2, 28)])
    func theSafePaceLastsAndOneMoreDoesNot(lastDay: Date) {
        let now = date(2026, 12, 30, 10)
        // 1,850.74 in all: overdue, today, and at the end of the last day.
        let debts = [debt("Overdue", d("99.99"), due: date(2026, 12, 1)), debt("Today", 500, due: now), debt("Last", d("1250.75"), due: lastDay.addingTimeInterval(82_800))]
        let dues = debts.map { Due(name: $0.personName, date: $0.dueDate!, amount: $0.amount) }
        func lasts(_ pool: Decimal, _ daily: Decimal) -> Bool {
            switch MoneyForecast(pool: pool, dues: dues, now: now, calendar: manila).outcome(spending: daily) {
            case let .lasts(through, _, _): through >= lastDay
            case .beyond: true
            case .notEvenToday: false
            }
        }
        for step in 0..<150 {
            let pool = d("1850.74") + Decimal(step) * d("137.31")
            let safe = SafeToSpendCalculator(payday: .flexible(through: lastDay), calendar: manila).snapshot(holdings: cash(pool), debts: debts, now: now)
            #expect(safe.debts.count == 3 && lasts(pool, safe.dailyPace), "\(pool)")
            // Already more than the exact pace, so anything higher runs out too.
            #expect(!lasts(pool, safe.dailyPace + 1), "\(pool)")
        }
    }
}

@MainActor
@Suite struct MoneyAheadTests {
    @MainActor private struct World {
        let f: Fixture
        var calculator = SafeToSpendCalculator(payday: .flexible(through: date(2027, 1, 31, in: local)), calendar: local)
        var now = date(2026, 12, 30, 10, in: local)

        init(cash: Decimal) throws {
            f = try Fixture()
            try f.ledger.reconcile(try f.account("Cash"), actualBalance: cash, date: now)
        }
        @discardableResult func bill(_ name: String, _ amount: Decimal, cycle: BillingCycle = .monthly, day: Int = 1, from start: Date, code: String = AppDefaults.baseCurrencyCode) throws -> RecurringBill {
            let bill = RecurringBill(name: name, category: .other, amount: amount, currencyCode: code, billingCycle: cycle, dueDay: day, startDate: start)
            f.context.insert(bill)
            bill.fundingAccount = try f.account("Cash")
            return bill
        }
        /// Records the debt only, so no balance moves.
        @discardableResult func owe(_ name: String, _ amount: Decimal, due: Date?, _ direction: DebtDirection = .iOwe) throws -> DebtEntry {
            try DebtLedgerService(context: f.context).save(DebtDraft(direction: direction, personName: name, amount: amount, date: date(2026, 11, 1, in: local), dueDate: due))
        }
        func repay(_ entry: DebtEntry, _ amount: Decimal, from account: Account? = nil) throws {
            try DebtLedgerService(context: f.context).repay(entry, amount: amount, account: account, date: now)
        }
        private func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try f.context.fetch(FetchDescriptor<T>()) }
        func safe(rate: Decimal? = nil) throws -> SafeToSpendSnapshot {
            calculator.snapshot(accounts: try all(Account.self), bills: try all(RecurringBill.self), people: try all(DebtPerson.self), rate: rate, now: now)
        }
        func forecast(rate: Decimal? = nil) throws -> MoneyForecast {
            calculator.forecast(accounts: try all(Account.self), bills: try all(RecurringBill.self), people: try all(DebtPerson.self), rate: rate, now: now)
        }
    }
    /// Neither the base currency nor a problem in a US fork.
    private let foreign = AppDefaults.baseCurrencyCode == "USD" ? "XTS" : "USD"

    // MARK: Safe to spend

    @Test func aJanuaryDebtAndBillLowerThePaceAndAStipendRaisesIt() throws {
        let w = try World(cash: 10_000)
        try w.owe("Ana", 3_000, due: date(2027, 1, 15, in: local))
        // 7,000 over 33 days is 212.12.
        let debtOnly = try w.safe()
        #expect(debtOnly.owed == 3_000 && debtOnly.safePool == 7_000 && debtOnly.daysUntilPayday == 33 && debtOnly.dailyPace == 212)
        #expect(!debtOnly.isPayday && debtOnly.lastDay == date(2027, 1, 31, in: local))
        // 6,000 over 33 is 181.81.
        try w.bill("Load", 1_000, day: 5, from: w.now)
        #expect(try w.safe().dailyPace == 181)
        // 11,000 over 33 is 333.33.
        try w.f.ledger.save(TransactionDraft(type: .income, amount: 5_000, date: w.now, account: try w.f.account("Cash")))
        #expect(try w.safe().dailyPace == 333)
    }

    @Test func aBillOnTheLastDayCountsAndTheNextDaysDoesNot() throws {
        let w = try World(cash: 10_000)
        try w.bill("Last day", 500, day: 31, from: date(2027, 1, 1, in: local))
        try w.bill("Next day", 900, day: 1, from: date(2027, 1, 10, in: local))
        let safe = try w.safe()
        #expect(safe.unpaid.map(\.name) == ["Last day"] && safe.safePool == 9_500)
    }

    @Test func onlyWhatYouOweByThenIsSubtracted() throws {
        let w = try World(cash: 10_000)
        try w.owe("Owes me", 500, due: date(2027, 1, 5, in: local), .owedToMe)
        try w.owe("Overdue", 1_000, due: date(2026, 12, 20, in: local))
        try w.owe("Last day", 800, due: date(2027, 1, 31, 23, in: local))
        try w.owe("Later", 700, due: date(2027, 2, 1, in: local))
        try w.owe("Undated", 600, due: nil)
        let partly = try w.owe("Partly", 900, due: date(2027, 1, 10, in: local)), settled = try w.owe("Settled", 300, due: date(2027, 1, 10, in: local))
        try w.repay(partly, 400)
        try w.repay(settled, 300)
        try DebtLedgerService(context: w.f.context).setForgiven(true, try w.owe("Forgiven", 200, due: date(2027, 1, 10, in: local)))

        let safe = try w.safe()
        #expect(safe.debts.map(\.personName) == ["Overdue", "Partly", "Last day"] && safe.debts.map(\.isOverdue) == [true, false, false])
        #expect(safe.debts.map(\.amount) == [1_000, 500, 800] && safe.owed == 2_300)
        #expect(safe.undatedDebts.map(\.personName) == ["Undated"])
        // 7,700 over 33 is 233.33.
        #expect(safe.safePool == 7_700 && safe.dailyPace == 233)
        // Paying what was set aside changes nothing.
        try w.repay(partly, 100, from: try w.f.account("Cash"))
        let after = try w.safe()
        #expect(after.spendablePool == 9_900 && after.owed == 2_200 && after.safePool == 7_700)
    }

    @Test func debtsCountBeforeAFixedPaydayToo() throws {
        var w = try World(cash: 10_000)
        w.calculator.payday = .kinsenas
        w.now = date(2026, 12, 21, 10, in: local)
        try w.owe("Before", 3_000, due: date(2026, 12, 29, 20, in: local))
        try w.owe("On payday", 500, due: date(2026, 12, 30, in: local))
        let safe = try w.safe()
        // 7,000 over 9 days is 777.77.
        #expect(safe.debts.map(\.personName) == ["Before"] && safe.isPayday && safe.daysUntilPayday == 9 && safe.dailyPace == 777)
    }

    @Test(arguments: [
        (Decimal(2_000), Decimal(0), Decimal(1_000), SafeToSpendSnapshot.Shortage.bills), (2_999, 500, 501, .bills),
        (3_000, 500, 500, .buffer), (-10, 0, 3_010, .balance)
    ])
    func aShortfallCountsDebts(cash: Decimal, buffer: Decimal, short: Decimal, shortage: SafeToSpendSnapshot.Shortage) throws {
        var w = try World(cash: cash)
        w.calculator.buffer = buffer
        try w.owe("Ana", 3_000, due: date(2027, 1, 15, in: local))
        let safe = try w.safe()
        #expect(safe.shortfall == short && safe.shortage == shortage && safe.dailyPace == 0 && safe.status == .shortfall)
    }

    // MARK: Forecast

    @Test func aMonthlyBillIsPaidEveryMonth() throws {
        let w = try World(cash: 10_000)
        try w.bill("Rent", 1_000, day: 5, from: w.now)
        let forecast = try w.forecast()
        #expect(forecast.dues.count == 24)
        // 6 days to 4 January, 31 to 4 February, 28 to 4 March, then 500 left for 5.
        #expect(forecast.outcome(spending: 100) == .lasts(through: date(2027, 3, 9, in: local), days: 70, stoppedBy: nil))
    }

    @Test func aWeeklyBillIsPaidEveryWeek() throws {
        let w = try World(cash: 1_000)
        try w.bill("Laundry", 150, cycle: .weekly, from: date(2027, 1, 1, in: local))
        // 2 days, 150 on the 1st, 7 days, 150 on the 8th, then 250 left for 5.
        #expect(try w.forecast().outcome(spending: 50) == .lasts(through: date(2027, 1, 12, in: local), days: 14, stoppedBy: nil))
    }

    @Test func aBillPaidEarlyIsNotPaidAgain() throws {
        let w = try World(cash: 3_000), expected = MoneyForecast.Outcome.lasts(through: date(2027, 1, 18, in: local), days: 20, stoppedBy: nil)
        let rent = try w.bill("Rent", 1_000, day: 5, from: w.now)
        #expect(try w.forecast().outcome(spending: 100) == expected)
        let january = try #require(rent.unpaidOccurrences(through: date(2027, 1, 31, in: local)).first)
        try w.f.ledger.log(rent, for: january, rate: nil, date: w.now)
        let after = try w.forecast()
        #expect(after.pool == 2_000 && after.dues.first?.date == date(2027, 2, 5, in: local) && after.outcome(spending: 100) == expected)
    }

    @Test func theBufferAndParkedMoneyAreLeftAlone() throws {
        var w = try World(cash: 1_000)
        let savings = try w.f.ledger.addAccount(name: "GSave", kind: .eWallet, isSpendable: false)
        try w.f.ledger.reconcile(savings, actualBalance: 5_000, date: w.now)
        w.calculator.buffer = 400
        #expect(try w.forecast().pool == 600)
        w.calculator.buffer = -50
        #expect(try w.forecast().pool == 1_000)
    }

    @Test func aDollarBillWithoutARateIsNamedOnce() throws {
        let w = try World(cash: 1_000)
        try w.bill("Music", 20, day: 5, from: w.now, code: foreign)
        let unknown = try w.forecast(), known = try w.forecast(rate: 50)
        #expect(unknown.uncounted == ["Music"] && unknown.dues.isEmpty)
        #expect(known.uncounted.isEmpty && known.dues.first?.amount == 1_000)
    }

    @Test func onlyDatedDebtsYouOweAreForecast() throws {
        let w = try World(cash: 1_000)
        try w.owe("Owes me", 500, due: date(2027, 1, 2, in: local), .owedToMe)
        try w.owe("Undated", 500, due: nil)
        try w.repay(try w.owe("Ana", 1_000, due: date(2027, 1, 3, in: local)), 300)
        let forecast = try w.forecast()
        #expect(forecast.dues == [MoneyForecast.Due(name: "Ana", date: date(2027, 1, 3, in: local), amount: 700, isDebt: true)])
        // 4 days cost 400, which leaves 600 for the 700.
        #expect(forecast.outcome(spending: 100) == .lasts(through: date(2027, 1, 2, in: local), days: 4, stoppedBy: "Ana"))
    }
}
