import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct BillLoggingTests {
    func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }
    /// A currency that is never the base, so conversion is tested in a US fork too.
    let foreign = AppDefaults.baseCurrencyCode == "USD" ? "XTS" : "USD"

    private func bill(_ f: Fixture, _ amount: Decimal = 100, day: Int = 5, code: String? = nil, cycle: BillingCycle = .monthly, category: BillCategory = .rent,
                      start: Date? = nil, auto: Bool = false, account: String? = "Cash") throws -> RecurringBill {
        let bill = RecurringBill(name: "Bill", category: category, amount: amount, currencyCode: code ?? AppDefaults.baseCurrencyCode, billingCycle: cycle,
                                 dueDay: day, startDate: start ?? date(2026, 10, 1), autoLogExpense: auto)
        f.context.insert(bill)
        bill.fundingAccount = try account.map(f.account)
        return bill
    }

    @Test func automaticBillsLogEachPeriodOnceOnItsDueDate() throws {
        let f = try Fixture()
        let rent = try bill(f, auto: true), manual = try bill(f)
        for _ in 1...3 { f.ledger.logAutomaticBills(rate: nil, now: date(2026, 12, 27, 9)) }
        #expect(try f.rows().compactMap(\.billPeriodKey).sorted() == ["2026-10", "2026-11", "2026-12"])
        #expect(try f.rows().map(\.date).max() == date(2026, 12, 5))
        #expect(rent.lastLoggedPeriodKey == "2026-12" && manual.lastLoggedPeriodKey == nil)
        #expect(try f.account("Cash").balance == -300)

        // A lost marker still can't cause a duplicate, and a deleted automatic row stays deleted.
        rent.lastLoggedPeriodKey = nil
        f.ledger.logAutomaticBills(rate: nil, now: date(2026, 12, 27))
        #expect(try f.rows().count == 3)
        rent.lastLoggedPeriodKey = "2026-12"
        try f.ledger.delete(try #require(try f.rows().first { $0.billPeriodKey == "2026-12" }))
        f.ledger.logAutomaticBills(rate: nil, now: date(2026, 12, 28))
        #expect(try f.rows().count == 2)
    }

    @Test func automaticBillsWaitForAnAccountAndARealRate() throws {
        let f = try Fixture()
        let dollar = try bill(f, 20, code: foreign, start: date(2026, 12, 1), auto: true)
        let orphan = try bill(f, start: date(2026, 12, 1), auto: true, account: nil)
        f.ledger.logAutomaticBills(rate: nil, now: date(2026, 12, 27))
        #expect(try f.rows().isEmpty)
        #expect(DueBill.unpaid([dollar, orphan], through: date(2026, 12, 27), rate: nil, now: date(2026, 12, 27)).filter(\.isDue).count == 2)
        f.ledger.logAutomaticBills(rate: d("64.5"), now: date(2026, 12, 27))
        let row = try #require(try f.rows().first)
        #expect(try f.rows().count == 1 && row.amount == 1290 && row.fxRateUsed == d("64.5"))
    }

    @Test func logNowRefusesRepeatsAndDeletingMakesItDueAgain() throws {
        let f = try Fixture()
        let rent = try bill(f), end = date(2026, 12, 27)
        let due = rent.unpaidOccurrences(through: end)
        #expect(due.map(\.periodKey) == ["2026-10", "2026-11", "2026-12"])

        // Paying December first must not hide the two before it.
        let row = try f.ledger.log(rent, for: due[2], rate: nil)
        #expect(rent.unpaidOccurrences(through: end).map(\.periodKey) == ["2026-10", "2026-11"])
        #expect(throws: LedgerError.billAlreadyLogged(name: "Bill")) { try f.ledger.log(rent, for: due[2], rate: nil) }

        // Skipping logs nothing and only removes the oldest.
        try f.ledger.skipNext(rent, through: end)
        #expect(try f.rows().count == 1)
        #expect(rent.unpaidOccurrences(through: end).map(\.periodKey) == ["2026-11"])
        try f.ledger.log(rent, for: due[1], rate: nil, date: end)
        #expect(rent.unpaidOccurrences(through: end).isEmpty && rent.lastLoggedPeriodKey == "2026-12")

        try f.ledger.delete(row)
        #expect(rent.unpaidOccurrences(through: end).map(\.periodKey) == ["2026-12"])
    }

    @Test func monthlyTotalAveragesCyclesConvertsAndSplits() throws {
        let f = try Fixture()
        let bills = [try bill(f, 1200, cycle: .yearly, category: .subscription), try bill(f, 20, code: foreign, category: .subscription),
                     try bill(f, 300, cycle: .weekly, category: .mobileLoad), try bill(f, 12_000), try bill(f, 999)]
        bills[4].isActive = false
        let totals = BillTotals(bills, rate: 60)
        #expect(totals.subscriptions == 1300 && totals.essentials == 13_300 && totals.total == 14_600)
        #expect(BillTotals(bills, rate: nil).uncounted == ["Bill"] && BillTotals(bills, rate: nil).total == 13_400)
    }

    @Test func editingKeepsHistoryAndNeverInventsDebt() throws {
        let f = try Fixture()
        let now = date(2026, 12, 27)
        let editor = BillEditorModel(today: now)
        #expect(!editor.canSave)
        editor.draft.name = " Rent "; editor.amountText = "12,000"; editor.draft.dueDay = 1; editor.draft.fundingAccount = try f.account("Cash")
        #expect(editor.canSave && editor.save(with: f.ledger))
        let rent = try #require(try f.context.fetch(FetchDescriptor<RecurringBill>()).first)
        #expect(rent.name == "Rent" && rent.amount == 12_000 && rent.unpaidOccurrences(through: now).isEmpty)

        // Paused for two months, then active again: nothing is owed for the gap.
        rent.isActive = false
        var draft = BillEditorModel(rent, today: date(2027, 3, 10)).draft
        draft.isActive = true
        try f.ledger.save(draft, editing: rent, now: date(2027, 3, 10))
        #expect(rent.unpaidOccurrences(through: date(2027, 3, 10)).isEmpty)
        #expect(rent.unpaidOccurrences(through: date(2027, 4, 1)).map(\.periodKey) == ["2027-04"])

        // A new cycle starts today, not back when the bill was created.
        let switched = BillEditorModel(rent, today: date(2027, 3, 10))
        switched.cycle = .yearly
        #expect(switched.save(with: f.ledger) && rent.unpaidOccurrences(through: date(2027, 3, 10)).map(\.periodKey) == ["2027"])

        let row = try f.ledger.log(rent, for: rent.unpaidOccurrences(through: date(2027, 3, 10))[0], rate: nil)
        try f.ledger.delete(rent)
        #expect(try f.rows().count == 1 && row.title == "Rent" && row.bill == nil)
        #expect(throws: LedgerError.nameRequired) { try f.ledger.save(BillDraft(amount: 1)) }
    }
}
