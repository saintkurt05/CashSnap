import Foundation
import SwiftData
import Testing
@testable import Pitaka

private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }()
private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

@MainActor
@Suite struct CategoryLimitTests {
    private func spend(_ f: Fixture, _ amount: String, _ category: String?, on day: Date, fee: String? = nil) throws {
        try f.ledger.save(TransactionDraft(type: .expense, amount: d(amount), date: day, account: try f.account("Cash"), categoryID: category, feeAmount: fee.map(d)))
    }

    @Test func countsOneMonthOfOneCategory() throws {
        let f = try Fixture()
        try spend(f, "120.10", "food", on: date(2027, 1, 1))
        try spend(f, "79.90", "food", on: date(2027, 1, 31, 23), fee: "15")
        try spend(f, "500", "food", on: date(2026, 12, 31, 23))
        try spend(f, "40", "transport", on: date(2027, 1, 5))
        var limits = CategoryLimits()
        limits["food"] = 2000
        let budgets = limits.budgets(try f.rows(), month: date(2027, 1, 10), calendar: calendar)
        #expect(budgets.map(\.id) == ["food"])
        #expect(budgets.first?.spent == 200 && budgets.first?.left == 1800 && budgets.first?.isOver == false)
    }

    @Test func saysHowFarOver() throws {
        let f = try Fixture()
        try spend(f, "300.50", "fun", on: date(2027, 1, 3))
        try spend(f, "10", "a-category-that-is-gone", on: date(2027, 1, 3))
        var limits = CategoryLimits()
        (limits["fun"], limits["other"]) = (300, 10)
        let budgets = limits.budgets(try f.rows(), month: date(2027, 1, 3), calendar: calendar)
        #expect(budgets.map(\.left) == [d("-0.50"), 0] && budgets.map(\.isOver) == [true, false])
    }

    @Test func aSplitBillCountsOnlyYourShare() throws {
        let f = try Fixture()
        let draft = TransactionDraft(type: .expense, amount: 900, date: date(2027, 1, 3), account: try f.account("Cash"), categoryID: "food")
        _ = try DebtLedgerService(context: f.context).split(draft, shares: [.init(name: "Sample friend", amount: 600)])
        var limits = CategoryLimits()
        limits["food"] = 1000
        #expect(limits.budgets(try f.rows(), month: date(2027, 1, 3), calendar: calendar).first?.spent == 300)
    }

    @Test func keepsExactTextAndDropsZero() throws {
        var limits = CategoryLimits()
        (limits["food"], limits["fun"], limits["other"]) = (d("2000.05"), 0, -5)
        let copy = try #require(CategoryLimits(rawValue: limits.rawValue))
        #expect(copy == limits && copy["food"] == d("2000.05") && copy["fun"] == nil && copy["other"] == nil)
        limits["food"] = nil
        #expect(limits.rawValue == "{}" && CategoryLimits(rawValue: "broken") == nil)
    }
}

@MainActor
@Suite struct StretchIncomeTests {
    @Test func offersSpansThenMonthEnds() {
        let found = PaydaySchedule.stretches(from: date(2027, 1, 2, 15), calendar: calendar)
        #expect(found.map(\.end) == [date(2027, 1, 15), date(2027, 1, 31), date(2027, 2, 1), date(2027, 2, 28), date(2027, 3, 31)])
        #expect(found.map(\.isMonthEnd) == [false, true, false, true, true])
        #expect(PaydaySchedule.flexible(through: found[0].end).daysUntilPayday(from: date(2027, 1, 2), calendar: calendar) == 14)
    }

    @Test func aMonthFromTheFirstIsTheMonthEnd() {
        let found = PaydaySchedule.stretches(from: date(2027, 1, 1), calendar: calendar).map(\.end)
        #expect(found == [date(2027, 1, 14), date(2027, 1, 31), date(2027, 2, 28), date(2027, 3, 31)])
    }

    @Test(arguments: [("stipend", 0, true, true), ("allowance", 0, true, true), ("freelance", 0, true, false), ("stipend", 10, true, false), ("stipend", 0, false, false)])
    func asksOnlyForMoneyToLiveOn(category: String, daysAgo: Int, isFlexible: Bool, asks: Bool) throws {
        let f = try Fixture(), model = QuickLogModel(mode: .income, account: try f.account("GCash"), locale: Locale(identifier: "en_PH"))
        model.prepare(accounts: try f.context.fetch(FetchDescriptor<Account>()), history: [], assets: [], fx: nil)
        for digit in [5, 0, 0] { model.press(.digit(digit)) }
        model.select(categoryID: category)
        model.date = .now.addingTimeInterval(Double(-daysAgo) * 86_400)
        #expect(!model.asksHowLong(.flexible(through: .now)))
        #expect(model.save(with: f.ledger))
        #expect(model.asksHowLong(isFlexible ? .flexible(through: .now) : .kinsenas) == asks)
    }
}
