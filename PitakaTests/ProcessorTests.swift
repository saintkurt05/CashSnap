import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct ProcessorTests {
    let foreign = AppDefaults.baseCurrencyCode == "USD" ? "XTS" : "USD"
    func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

    private func bill(_ f: Fixture, _ amount: Decimal, code: String = AppDefaults.baseCurrencyCode, start: Date) throws -> RecurringBill {
        let bill = RecurringBill(name: "Bill", category: .subscription, amount: amount, currencyCode: code, dueDay: 31, startDate: start, autoLogExpense: true)
        f.context.insert(bill)
        bill.fundingAccount = try f.account("Cash")
        return bill
    }

    @Test func missedMonthsLogOnceEachOnTheirOwnDueDate() throws {
        let f = try Fixture()
        _ = try bill(f, 100, start: date(2027, 1, 15))
        let processor = RecurringBillProcessor(context: f.context)
        #expect(processor.run(rate: nil, now: date(2027, 1, 30, 23)) == 0)
        #expect(processor.run(rate: nil, now: date(2027, 4, 30, 8)) == 4)
        #expect(processor.run(rate: nil, now: date(2027, 4, 30, 8)) == 0)
        #expect(try f.rows().map(\.date).sorted() == [date(2027, 1, 31), date(2027, 2, 28), date(2027, 3, 31), date(2027, 4, 30)])
        #expect(try f.account("Cash").balance == -400)
    }

    @Test func dollarBillsWaitForAPublishedRate() throws {
        let f = try Fixture()
        _ = try bill(f, 20, code: foreign, start: date(2026, 12, 1))
        let processor = RecurringBillProcessor(context: f.context), now = date(2026, 12, 31)
        let sample = FXQuote(rate: 50, source: "Sample", publishedAt: now, fetchedAt: now, isSample: true)
        let real = FXQuote(rate: d("64.1053"), source: "Test", publishedAt: now, fetchedAt: now)
        #expect(processor.run(rate: sample.publishedRate, now: now) == 0)
        #expect(processor.run(rate: real.publishedRate, now: now) == 1)
        #expect(processor.run(rate: 99, now: now) == 0)
        let row = try #require(try f.rows().first)
        #expect(row.amount == d("1282.106") && row.fxRateUsed == d("64.1053"))
    }

    @Test func pausedManualAndAlreadyPaidBillsAreLeftAlone() throws {
        let f = try Fixture()
        let start = date(2026, 12, 1), now = date(2026, 12, 31, 9)
        try bill(f, 1, start: start).isActive = false
        try bill(f, 2, start: start).autoLogExpense = false
        let paid = try bill(f, 4, start: start)
        try f.ledger.log(paid, for: try #require(paid.unpaidOccurrences(through: now).first), rate: nil, date: now)
        #expect(RecurringBillProcessor(context: f.context).run(rate: nil, now: now) == 0)
        #expect(try f.account("Cash").balance == -4)
    }
}
