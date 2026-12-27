import Foundation
import Testing
@testable import Pitaka

@MainActor
@Suite struct MonthReviewTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c
    }()
    func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

    @Test func ranksSpendingWithBillsAsOneLineAndLeavesFeesOut() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), bank = try f.account("Landbank")
        let now = date(2026, 12, 20), categories = AppDefaults.categories.filter { $0.kind == .expense && $0.id != "other" }
        try #require(categories.count >= 2)
        func spend(_ amount: Decimal, _ category: String?, on day: Date) throws {
            try f.ledger.save(TransactionDraft(type: .expense, amount: amount, date: day, account: cash, categoryID: category))
        }
        try spend(100, categories[0].id, on: now)
        try spend(150, categories[0].id, on: date(2026, 12, 1))
        try spend(50, categories[1].id, on: now)
        try spend(120, "removed-category", on: now)
        try spend(80, nil, on: now)
        try spend(9_999, categories[1].id, on: date(2026, 11, 30, 23))
        for (name, amount) in [("Rent", 300), ("Load", 100)] {
            let bill = RecurringBill(name: name, category: .other, amount: Decimal(amount), dueDay: 5, startDate: date(2026, 12, 1))
            f.context.insert(bill)
            try f.ledger.save(TransactionDraft(type: .recurringBill, amount: Decimal(amount), date: now, account: cash, bill: bill, billPeriodKey: "2026-12"))
        }
        // The fees are the largest single amount, and still aren't a category.
        try f.ledger.save(TransactionDraft(type: .fee, amount: 85, date: now, account: cash))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 5_000, date: now, account: cash, destinationAccount: bank, feeAmount: 15))
        try f.ledger.save(TransactionDraft(type: .income, amount: 4_000, date: now, account: cash))

        let review = MonthReview(try f.rows(), month: now, now: now, calendar: calendar)
        #expect(review.totals.spent == 1000 && review.totals.fees == 100 && review.totals.net == 3000 && review.totals.savingsRate == 75)
        #expect(review.topCategories.map(\.name) == ["Bills", categories[0].name, Pitaka.Category.find("other")?.name ?? "Other"])
        #expect(review.topCategories.map(\.amount) == [400, 250, 200])
        #expect(review.topCategories.map(\.percent) == [40, 25, 20])
        #expect(Set(review.topCategories.map(\.id)).count == 3)
    }

    @Test func savingsRateIsMissingWithoutIncomeAndNegativeWhenOverspent() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), now = date(2026, 12, 20)
        try f.ledger.save(TransactionDraft(type: .expense, amount: 150, date: now, account: cash))
        #expect(MonthReview(try f.rows(), month: now, now: now, calendar: calendar).totals.savingsRate == nil)
        try f.ledger.save(TransactionDraft(type: .income, amount: 100, date: now, account: cash))
        let review = MonthReview(try f.rows(), month: now, now: now, calendar: calendar)
        #expect(review.totals.net == -50 && review.totals.savingsRate == -50)
    }

    @Test func stepsBetweenTheFirstLoggedMonthAndThisOne() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), now = date(2027, 1, 10)
        #expect(MonthReview([], month: now, now: now, calendar: calendar).previousMonth == nil)
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: date(2026, 11, 5), account: cash))
        let rows = try f.rows()
        let january = MonthReview(rows, month: now, now: now, calendar: calendar)
        #expect(january.month == date(2027, 1, 1) && january.nextMonth == nil && january.previousMonth == date(2026, 12, 1))
        #expect(january.totals.isEmpty && january.topCategories.isEmpty)
        let november = MonthReview(rows, month: date(2026, 11, 30, 23), now: now, calendar: calendar)
        #expect(november.previousMonth == nil && november.nextMonth == date(2026, 12, 1) && !november.totals.isEmpty)
    }

    @Test func suggestsLastMonthOnlyInTheFirstWeekAndOnlyWithEntries() throws {
        let f = try Fixture()
        #expect(MonthReview.suggestedMonth([], now: date(2027, 1, 3), calendar: calendar) == date(2027, 1, 1))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: date(2026, 12, 31, 23), account: try f.account("Cash")))
        let rows = try f.rows()
        #expect(MonthReview.suggestedMonth(rows, now: date(2027, 1, 7, 23), calendar: calendar) == date(2026, 12, 1))
        #expect(MonthReview.suggestedMonth(rows, now: date(2027, 1, 8), calendar: calendar) == date(2027, 1, 1))
        #expect(MonthReview.suggestedMonth(rows, now: date(2027, 2, 3), calendar: calendar) == date(2027, 2, 1))
    }

    @Test func reconcileChecksLastForTheirCalendarMonth() throws {
        let cash = UUID(), bank = UUID()
        var checks = ReconcileChecks()
        checks.mark(cash, now: date(2026, 12, 31, 23), calendar: calendar)
        #expect(checks.date(for: cash, now: date(2026, 12, 1), calendar: calendar) == date(2026, 12, 31, 23))
        #expect(checks.date(for: cash, now: date(2027, 1, 1), calendar: calendar) == nil && checks.date(for: bank, calendar: calendar) == nil)
        #expect(ReconcileChecks(rawValue: checks.rawValue) == checks && ReconcileChecks(rawValue: "broken") == nil)

        checks.mark(bank, now: date(2027, 1, 2), calendar: calendar)
        #expect(checks.date(for: cash, now: date(2026, 12, 31), calendar: calendar) == nil) // Old checks are dropped.
        checks.clear(bank)
        #expect(checks == ReconcileChecks())
    }
}
