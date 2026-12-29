import Foundation
import SwiftData
import Testing
@testable import Pitaka

private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }()
private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

@Suite struct PaydayScheduleTests {
    private func check(_ schedule: PaydaySchedule, on now: Date, next: Date, days: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(schedule.nextPayday(after: now, calendar: calendar) == next, sourceLocation: sourceLocation)
        #expect(schedule.daysUntilPayday(from: now, calendar: calendar) == days, sourceLocation: sourceLocation)
    }

    @Test func kinsenasRollsOverOnPaydayMorning() {
        check(.kinsenas, on: date(2026, 12, 28, 23), next: date(2026, 12, 30), days: 2)
        check(.kinsenas, on: date(2026, 12, 29), next: date(2026, 12, 30), days: 1)
        check(.kinsenas, on: date(2026, 12, 30), next: date(2027, 1, 15), days: 16)
        check(.kinsenas, on: date(2026, 12, 31), next: date(2027, 1, 15), days: 15)
        check(.kinsenas, on: date(2026, 4, 15, 8), next: date(2026, 4, 30), days: 15)
        #expect(PaydaySchedule.kinsenas.currentPayday(on: date(2027, 1, 3), calendar: calendar) == date(2026, 12, 30))
        #expect(PaydaySchedule.kinsenas.currentPayday(on: date(2026, 12, 15, 9), calendar: calendar) == date(2026, 12, 15))
    }

    @Test func the30thIsFebruarysLastDay() {
        check(.kinsenas, on: date(2027, 2, 15), next: date(2027, 2, 28), days: 13)
        check(.kinsenas, on: date(2027, 2, 28), next: date(2027, 3, 15), days: 15)
        check(.kinsenas, on: date(2028, 2, 20), next: date(2028, 2, 29), days: 9)
        check(.kinsenas, on: date(2028, 2, 28), next: date(2028, 2, 29), days: 1)
        check(.kinsenas, on: date(2028, 2, 29), next: date(2028, 3, 15), days: 15)
    }

    @Test func monthlyUsesTheLastDayOfShorterMonths() {
        check(.monthly(day: 31), on: date(2026, 4, 1), next: date(2026, 4, 30), days: 29)
        check(.monthly(day: 31), on: date(2026, 4, 30), next: date(2026, 5, 31), days: 31)
        check(.monthly(day: 31), on: date(2027, 1, 31), next: date(2027, 2, 28), days: 28)
        check(.monthly(day: 5), on: date(2026, 12, 5), next: date(2027, 1, 5), days: 31)
    }

    @Test func biweeklyCountsBothWaysFromTheAnchor() {
        let anchor = date(2026, 12, 18)
        check(.biweekly(anchor: anchor), on: anchor, next: date(2027, 1, 1), days: 14)
        check(.biweekly(anchor: anchor), on: date(2026, 12, 31), next: date(2027, 1, 1), days: 1)
        check(.biweekly(anchor: anchor), on: date(2026, 12, 17), next: anchor, days: 1)
        check(.biweekly(anchor: anchor), on: date(2026, 12, 4), next: anchor, days: 14)
        check(.biweekly(anchor: anchor), on: date(2026, 12, 3), next: date(2026, 12, 4), days: 1)
    }

    @Test func everyDayOfFourYearsHasAPaydayAhead() {
        let schedules: [PaydaySchedule] = [.kinsenas, .monthly(day: 1), .monthly(day: 29), .monthly(day: 31), .biweekly(anchor: date(2026, 6, 5))]
        for offset in 0..<1_461 {
            let day = calendar.date(byAdding: .day, value: offset, to: date(2026, 1, 1))!
            for schedule in schedules {
                let next = schedule.nextPayday(after: day, calendar: calendar), current = schedule.currentPayday(on: day, calendar: calendar)
                #expect(current <= day && next > day && (1...31).contains(schedule.daysUntilPayday(from: day, calendar: calendar)))
            }
        }
    }

    @Test func survivesBeingStoredAsText() {
        for schedule in [PaydaySchedule.kinsenas, .monthly(day: 31), .biweekly(anchor: calendar.startOfDay(for: date(2026, 12, 8))),
                         .flexible(through: date(2027, 1, 31)), .flexible(through: date(2028, 2, 29))] {
            #expect(PaydaySchedule(rawValue: schedule.rawValue) == schedule)
        }
        for text in ["", "monthly", "monthly-0", "monthly-32", "biweekly-2026", "weekly-1"] { #expect(PaydaySchedule(rawValue: text) == nil) }
    }

    @Test(arguments: ["flexible", "flexible-", "flexible-soon", "flexible-2027-1", "flexible-2027-1-31-2", "flexible-2027-2-31", "flexible-2027-13-1", "flexible-x-2027-1-31"])
    func malformedChosenDaysAreRefused(text: String) { #expect(PaydaySchedule(rawValue: text) == nil) }
}

@MainActor
@Suite struct SafeToSpendCalculatorTests {
    private let calculator = SafeToSpendCalculator(payday: .kinsenas, calendar: calendar)
    /// Nine days before the 30th.
    private let now = date(2026, 12, 21, 10)
    /// Neither the base currency nor a problem in a US fork.
    private let foreign = AppDefaults.baseCurrencyCode == "USD" ? "XTS" : "USD"

    private func bill(_ name: String, _ amount: Decimal, day: Int, code: String = AppDefaults.baseCurrencyCode, in f: Fixture) -> RecurringBill {
        let bill = RecurringBill(name: name, category: .other, amount: amount, currencyCode: code, dueDay: day, startDate: date(2026, 12, 1))
        f.context.insert(bill)
        return bill
    }
    private func snapshot(_ f: Fixture, _ bills: [RecurringBill], rate: Decimal? = 58, buffer: Decimal = 0) throws -> SafeToSpendSnapshot {
        var calculator = calculator
        calculator.buffer = buffer
        return calculator.snapshot(accounts: try f.context.fetch(FetchDescriptor<Account>()), bills: bills, rate: rate, now: now)
    }

    @Test func aCoffeeMovesThePaceFrom680To660() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya"), btc = try f.asset("bitcoin")
        let wallet = try f.ledger.addAccount(name: "Maya Wallet", kind: .eWallet, parent: maya)
        let savings = try f.ledger.addAccount(name: "Maya Savings", kind: .eWallet, isSpendable: false, parent: maya)
        let gsave = try f.ledger.addAccount(name: "GSave", kind: .eWallet, isSpendable: false, parent: try f.account("GCash"))
        for (account, balance) in [(cash, 3_500), (wallet, 15_000), (savings, 40_000), (gsave, 9_000)] { try f.ledger.reconcile(account, actualBalance: Decimal(balance), date: now) }
        _ = try f.buy(btc, php: "6400", qty: "1")
        // 11,220 + 20 dollars at 58 = 12,380. The last two fall on and after payday.
        let bills = [bill("Rent", 11_220, day: 28, in: f), bill("Claude Pro", 20, day: 22, code: foreign, in: f), bill("On payday", 999, day: 30, in: f), bill("Later", 999, day: 31, in: f)]

        let before = try snapshot(f, bills)
        #expect(before.holdings.map(\.name) == ["Cash", "Maya Wallet", "Landbank"] && before.parked.map(\.name) == ["Maya Savings", "GSave"])
        #expect(before.spendablePool == 18_500 && before.unpaidBills == 12_380 && before.safePool == 6_120)
        #expect(before.daysUntilPayday == 9 && before.dailyPace == 680 && before.status == .healthy)
        #expect(before.unpaid.map(\.name) == ["Claude Pro", "Rent"])

        try f.ledger.save(TransactionDraft(type: .expense, amount: 180, date: now, account: wallet))
        let after = try snapshot(f, bills)
        #expect(after.dailyPace == 660)
        #expect(after.safePool == before.simulatePurchase(180).safePool && before.simulatePurchase(180).dailyPace == 660)
    }

    @Test func countingSavingsRaisesThePaceAndLeavesBalancesAlone() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        let savings = try f.ledger.addAccount(name: "Maya Savings", kind: .eWallet, isSpendable: false, parent: maya)
        try f.ledger.reconcile(savings, actualBalance: 9_000, date: now)
        #expect(try snapshot(f, []).safePool == 0)
        try f.ledger.setSpendable(true, savings)
        let counted = try snapshot(f, [])
        #expect(counted.dailyPace == 1_000 && counted.parked.isEmpty && savings.balance == 9_000)
        try f.ledger.setSpendable(false, savings)
        #expect(try snapshot(f, []).safePool == 0)
        // Its pockets decide, not the wallet around them.
        #expect(throws: LedgerError.useAPocket(name: "Maya")) { try f.ledger.setSpendable(false, maya) }
    }

    @Test func aPaidBillIsNotSubtractedTwice() throws {
        let f = try Fixture()
        let cash = try f.account("Cash")
        try f.ledger.reconcile(cash, actualBalance: 10_000, date: now)
        let load = bill("Load", 1_000, day: 24, in: f), old = bill("Paid before this cycle", 50, day: 3, in: f)
        old.lastLoggedPeriodKey = "2026-12"
        load.fundingAccount = cash
        let before = try snapshot(f, [load, old])
        #expect(before.safePool == 9_000 && before.paid.isEmpty)
        // Paying what was set aside changes nothing.
        let due = try #require(before.unpaid.first)
        try f.ledger.log(load, for: due.occurrence, rate: nil, date: now)
        let after = try snapshot(f, [load, old])
        #expect(after.safePool == 9_000 && after.spendablePool == 9_000 && after.unpaid.isEmpty)
        #expect(after.paid.map(\.name) == ["Load"])
        // The row alone is enough if the marker is lost.
        load.lastLoggedPeriodKey = nil
        #expect(try snapshot(f, [load, old]).safePool == 9_000)
    }

    @Test func overdueBillsAreStillOwedAndPausedOnesAreNot() throws {
        let f = try Fixture()
        try f.ledger.reconcile(try f.account("Cash"), actualBalance: 5_000, date: now)
        let overdue = bill("Overdue", 500, day: 10, in: f), paused = bill("Paused", 700, day: 25, in: f), dollars = bill("Dollars", 20, day: 25, code: foreign, in: f)
        paused.isActive = false
        let safe = try snapshot(f, [overdue, paused, dollars], rate: nil)
        #expect(safe.unpaidBills == 500 && safe.uncounted.map(\.name) == ["Dollars"])
    }

    @Test func aShortfallIsExactAndSaysWhatItIsFor() throws {
        let f = try Fixture()
        let cash = try f.account("Cash")
        try f.ledger.reconcile(cash, actualBalance: d("1000.50"), date: now)
        let rent = bill("Rent", 2_200, day: 28, in: f)
        let short = try snapshot(f, [rent])
        #expect(short.status == .shortfall && short.dailyPace == 0 && short.shortfall == d("1199.50") && short.shortage == .bills)
        #expect(try snapshot(f, [], buffer: 1_500).shortage == .buffer)
        #expect(try snapshot(f, [], buffer: -50).safePool == d("1000.50"))
        let even = try snapshot(f, [], buffer: d("1000.50"))
        #expect(even.status == .shortfall && even.shortfall == 0 && even.shortage == nil)
        try f.ledger.reconcile(cash, actualBalance: -10, date: now)
        #expect(try snapshot(f, []).shortage == .balance)

        let words = SafeToSpendPaceLine.words(for: short, isHidden: false)
        #expect(words.pace + words.rest == "\(Format.moneyWhole(0)) / day • \(Format.moneyWhole(1_200)) needed for upcoming bills")
        let hidden = SafeToSpendPaceLine.words(for: short, isHidden: true)
        #expect(hidden.pace + hidden.rest == "•••• / day safe to spend • 9 days left")
    }

    @Test func paceRoundsDownAndTurnsTight() throws {
        let f = try Fixture()
        let cash = try f.account("Cash")
        try f.ledger.reconcile(cash, actualBalance: 1_799, date: now)
        let tight = try snapshot(f, [])
        #expect(tight.dailyPace == 199 && tight.status == .tight)
        #expect(tight.dailyPace * Decimal(tight.daysUntilPayday) <= tight.safePool)
        try f.ledger.reconcile(cash, actualBalance: 1_800, date: now)
        #expect(try snapshot(f, []).status == .healthy)
    }

    @Test func tryingAPurchaseChangesNothingAndWarnsAboutSavings() throws {
        let holding = SafeToSpendSnapshot.Holding(id: UUID(), name: "Cash", balance: 6_120), savings = SafeToSpendSnapshot.Holding(id: UUID(), name: "GSave", balance: 9_000)
        let before = calculator.snapshot(holdings: [holding], parked: [savings], now: now)
        #expect(before.simulatePurchase(1_500).dailyPace == 513 && before.dailyPace == 680)
        func verdict(_ amount: Decimal) -> String { SafeToSpendDetailSheet.verdict(before: before, after: before.simulatePurchase(amount)) }
        #expect(verdict(1_500) == "Drops your pace from \(Format.moneyWhole(680)) / day to \(Format.moneyWhole(513)) / day.")
        #expect(verdict(6_120).contains(Format.moneyWhole(0)))
        #expect(verdict(7_000) == "That’s \(Format.money(880)) more than is safe before payday. It would mean dipping into GSave.")
    }
}
