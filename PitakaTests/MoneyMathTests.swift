import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct MoneyMathTests {
    private func row(_ type: TransactionType, _ amount: Decimal, fee: Decimal? = nil, in currency: FeeCurrency = .base,
                     rate: Decimal? = nil, quantity: Decimal? = nil, account: Account? = nil) -> Pitaka.Transaction {
        let row = Pitaka.Transaction(type: type, amount: amount)
        row.feeAmount = fee; row.feeCurrency = currency; row.fxRateUsed = rate; row.assetQuantity = quantity; row.account = account
        return row
    }

    @Test(arguments: ["0.1", "-0.1", "0", "0.000000000000000001", "99999999999999.99", "123456789012345678901234567890.12345678"])
    func amountsAreStoredDigitForDigit(text: String) {
        #expect(DecimalStorage.decode(DecimalStorage.encode(d(text))) == d(text))
        #expect(row(.adjustment, d(text)).amount == d(text))
    }

    @Test func centsNeverDrift() throws {
        #expect(d("0.1") + d("0.2") == d("0.3"))
        let f = try Fixture()
        let cash = try f.account("Cash"), bank = try f.account("Landbank")
        for _ in 1...100 { try f.ledger.save(TransactionDraft(type: .expense, amount: d("0.01"), account: cash)) }
        #expect(cash.balance == -1)
        // Still exact when a huge balance meets a single cent.
        try f.ledger.save(TransactionDraft(type: .income, amount: d("99999999999999.99"), account: bank))
        try f.ledger.save(TransactionDraft(type: .income, amount: d("0.01"), account: bank))
        #expect(bank.balance == d("100000000000000"))
    }

    @Test func dollarBillsConvertExactlyAndNeverGuess() {
        let foreign = RecurringBill(name: "A", category: .subscription, amount: d("19.99"), currencyCode: "XTS", dueDay: 1)
        #expect(foreign.amountInBase(usdRate: d("64.105")) == d("1281.45895"))
        #expect(foreign.amountInBase(usdRate: nil) == nil)
        let local = RecurringBill(name: "B", category: .rent, amount: 500, dueDay: 1)
        #expect(local.amountInBase(usdRate: 64) == 500 && local.amountInBase(usdRate: nil) == 500)
    }

    @Test func feesConvertAndLeaveTheRightPlace() {
        let base = row(.cryptoBuy, 6400, fee: 25, rate: 64, quantity: 2)
        #expect(base.feeInBase == 25 && base.sourceAccountDelta == -6425)
        let usd = row(.cryptoBuy, 6400, fee: d("1.5"), in: .usd, rate: 64, quantity: 2)
        #expect(usd.feeInBase == 96 && usd.sourceAccountDelta == -6496)
        // A coin fee is worth something, but it leaves the coins and not the account.
        let token = row(.cryptoBuy, 6400, fee: d("0.01"), in: .token, rate: 64, quantity: 2)
        #expect(token.feeInBase == 32 && token.sourceAccountDelta == -6400)
        // A sale pays its fee out of the proceeds.
        let sale = row(.cryptoSell, 6400, fee: 1, in: .usd, rate: 64, quantity: 2)
        #expect(sale.sourceAccountDelta == 6336)
        #expect(row(.income, 1000, fee: 15).sourceAccountDelta == 985)
        #expect(row(.transfer, 1000, fee: 15).sourceAccountDelta == -1015)
        #expect(row(.expense, 5).feeInBase == 0)
    }

    @Test func averageCostSurvivesUnevenBuysPartialSalesAndGifts() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func trade(_ side: HoldingMath.Trade.Side, _ quantity: String, at price: String, day: Double) -> HoldingMath.Trade {
            .init(side: side, quantity: d(quantity), unitPriceUSD: d(price), tokenFee: 0, date: start + day * 86_400, createdAt: start)
        }
        let buys = [trade(.buy, "1", at: "10", day: 0), trade(.buy, "3", at: "20", day: 1)]
        #expect(try HoldingMath.replay(buys).averageBuyPriceUSD == d("17.5"))
        // Out of order on purpose: dates decide. Selling keeps the average of what is left.
        let sold = try HoldingMath.replay([trade(.sell, "2", at: "30", day: 2)] + buys)
        #expect(sold == .init(quantity: 2, averageBuyPriceUSD: d("17.5"), realizedPnLUSD: 25))
        #expect(try HoldingMath.replay(buys + [trade(.buy, "4", at: "0", day: 2)]).averageBuyPriceUSD == d("8.75"))
        let dust = try HoldingMath.replay([trade(.buy, "0.000000000000000001", at: "60000", day: 0)])
        #expect(dust.quantity == d("0.000000000000000001") && dust.averageBuyPriceUSD == 60_000)
    }

    @Test func aYearOfAnyCycleAddsUpToWhatIsBilled() {
        func total(_ cycle: BillingCycle, _ amount: Decimal) -> Decimal {
            BillTotals([RecurringBill(name: "A", category: .rent, amount: amount, billingCycle: cycle, dueDay: 1)], rate: nil).total * 12
        }
        let cent = d("0.000001")
        #expect(total(.monthly, d("189.99")) == d("2279.88"))
        // Thirds don't end, so compare to well under a cent.
        #expect(abs(total(.weekly, 100) - 5200) < cent && abs(total(.yearly, 1000) - 1000) < cent)
        #expect(BillTotals([], rate: nil).total == 0)
    }

    @Test func totalsCountOnlyTheChosenAccounts() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), bank = try f.account("Landbank")
        try f.ledger.save(TransactionDraft(type: .income, amount: 1000, account: bank))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 400, account: bank, destinationAccount: cash, feeAmount: 15))
        try f.ledger.save(TransactionDraft(type: .expense, amount: d("35.50"), account: cash))
        let bill = RecurringBill(name: "Rent", category: .rent, amount: 200, dueDay: 1)
        f.context.insert(bill)
        try f.ledger.save(TransactionDraft(type: .recurringBill, amount: 200, account: cash, bill: bill, billPeriodKey: "2026-12", feeAmount: 5))

        let rows = try f.rows()
        let all = LedgerTotals(rows)
        #expect(all.income == 1000 && all.fees == 20 && all.bills == 200 && all.spent == d("255.50"))
        #expect(all.net == d("744.50") && all.savingsRate == d("74.45"))
        let onlyCash = LedgerTotals(rows, accountIDs: [cash.id]), onlyBank = LedgerTotals(rows, accountIDs: [bank.id])
        // The transfer arriving in Cash is neither income nor a fee there.
        #expect(onlyCash.income == 0 && onlyCash.fees == 5 && onlyCash.spent == d("240.50") && onlyCash.savingsRate == nil)
        #expect(onlyBank.spent == 15 && onlyBank.savingsRate == d("98.5"))
        #expect(onlyCash.net + onlyBank.net == all.net)
        #expect(LedgerTotals(rows, accountIDs: []).net == 0)
    }

    @Test func savingsRateCanBeNegativeOrMissing() {
        #expect(LedgerTotals([row(.income, 100), row(.expense, 150)]).savingsRate == -50)
        #expect(LedgerTotals([row(.income, 100)]).savingsRate == 100)
        #expect(LedgerTotals([row(.expense, 150)]).savingsRate == nil)
        #expect(LedgerTotals([row(.adjustment, 500), row(.transfer, 500)]).net == 0)
    }
}
