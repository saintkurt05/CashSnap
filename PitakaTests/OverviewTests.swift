import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct OverviewTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c
    }()
    func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

    private func coin(_ kind: AssetClass, usd: Decimal) -> AssetHolding {
        let asset = AssetHolding(coinID: UUID().uuidString, symbol: "X", name: "X", assetClass: kind, isWatchlistOnly: false)
        asset.quantity = usd; asset.currentPriceUSD = 1
        return asset
    }

    @Test func netWorthKeepsThreeBucketsAndCountsPocketsOnce() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .eWallet, parent: maya)
        try f.ledger.reconcile(wallet, actualBalance: 1000)
        try f.ledger.reconcile(try f.account("Cash"), actualBalance: d("50.25"))
        #expect(try f.context.fetch(FetchDescriptor<Account>()).postable.map(\.name) == ["Cash", "Wallet", "GCash", "Landbank"])
        let coins = CryptoSummary([coin(.stablecoin, usd: 10), coin(.crypto, usd: 5)])
        let all = try f.context.fetch(FetchDescriptor<Account>())

        let worth = NetWorth(accounts: all, coins: coins, rate: 60)
        #expect(worth.liquid == d("1050.25") && worth.stablecoins == 600 && worth.crypto == 300)
        #expect(worth.total() == d("1950.25"))
        #expect(worth.total(countingCrypto: false) == d("1650.25"))
        #expect(worth.total(countingStablecoins: false, countingCrypto: false) == d("1050.25"))

        // No rate: say so instead of guessing. No coins: zero needs no rate.
        #expect(NetWorth(accounts: all, coins: coins, rate: nil).crypto == nil)
        #expect(NetWorth(accounts: all, coins: CryptoSummary([]), rate: nil).crypto == 0)
    }

    @Test func safeToSpendReservesOnlyUnpaidBillsBeforePayday() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .eWallet, parent: maya)
        let savings = try f.ledger.addAccount(name: "Savings", kind: .eWallet, isSpendable: false, parent: maya)
        for (account, amount) in [(cash, 500), (wallet, 9500), (savings, 50_000)] { try f.ledger.reconcile(account, actualBalance: Decimal(amount)) }

        let now = date(2026, 12, 20, 14), start = date(2026, 11, 25)
        func bill(_ name: String, _ amount: Decimal, day: Int, code: String = AppDefaults.baseCurrencyCode, active: Bool = true) -> RecurringBill {
            let bill = RecurringBill(name: name, category: .other, amount: amount, currencyCode: code, dueDay: day, startDate: start)
            bill.isActive = active
            f.context.insert(bill)
            return bill
        }
        // A currency that is neither, so the dollar bill converts even in a US fork.
        let code = AppDefaults.baseCurrencyCode == "USD" ? "XTS" : "USD"
        let bills = [bill("Overdue", 100, day: 5), bill("Last day", 200, day: 31), bill("Paid", 400, day: 15), bill("Marked", 800, day: 10),
                     bill("Paused", 1600, day: 25, active: false), bill("Dollar", 20, day: 28, code: code)]
        try f.ledger.save(TransactionDraft(type: .recurringBill, amount: 400, account: cash, bill: bills[2], billPeriodKey: "2026-12"))
        // Days 28 and 31 also fell due in November, after the start date. Those were paid.
        bills[1].lastLoggedPeriodKey = "2026-11"
        bills[5].lastLoggedPeriodKey = "2026-11"
        bills[3].lastLoggedPeriodKey = "2026-12"

        let calculator = SafeToSpendCalculator(payday: .monthly(day: 1), calendar: calendar)
        let safe = calculator.snapshot(accounts: try f.context.fetch(FetchDescriptor<Account>()), bills: bills, rate: 60, now: now)
        #expect(safe.spendablePool == 9600)
        #expect(safe.unpaid.map(\.name) == ["Overdue", "Dollar", "Last day"])
        #expect(safe.unpaid.map(\.isOverdue) == [true, false, false])
        #expect(safe.unpaidBills == 1500 && safe.safePool == 8100 && safe.uncounted.isEmpty)

        let noRate = calculator.snapshot(accounts: [cash], bills: bills, rate: nil, now: now)
        #expect(noRate.uncounted.map(\.name) == ["Dollar"] && noRate.unpaidBills == 300)
    }

    @Test func aBillDueTodayIsNotOverdueAndNextMonthShowsAsUpcoming() {
        let bill = RecurringBill(name: "Rent", category: .rent, amount: 1, dueDay: 2, startDate: date(2026, 12, 3))
        let now = date(2026, 12, 27, 23)
        #expect(DueBill.unpaid([bill], through: date(2027, 1, 3), rate: nil, now: now, calendar: calendar).map(\.dueDate) == [date(2027, 1, 2)])
        #expect(SafeToSpendCalculator(payday: .monthly(day: 2), calendar: calendar).snapshot(accounts: [], bills: [bill], rate: nil, now: now).unpaid.isEmpty)
        #expect(DueBill.unpaid([bill], through: date(2027, 1, 2), rate: nil, now: date(2027, 1, 2, 23), calendar: calendar).map(\.isOverdue) == [false])
    }

    @Test func monthSummaryCountsFeesOnceAndIgnoresMovedMoney() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya"), btc = try f.asset("bitcoin")
        let now = date(2026, 12, 15)
        try f.ledger.save(TransactionDraft(type: .income, amount: 9000, date: now, account: cash))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 100, date: date(2026, 12, 1), account: cash))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 777, date: date(2026, 11, 30, 23), account: cash))
        try f.ledger.save(TransactionDraft(type: .fee, amount: 5, date: now, account: cash))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 1000, date: now, account: cash, destinationAccount: maya, feeAmount: 15))
        try f.ledger.save(TransactionDraft(type: .cryptoBuy, amount: 640, date: now, account: cash, asset: btc, assetQuantity: 1, feeAmount: 1, feeCurrency: .usd, fxRateUsed: 64))
        try f.ledger.reconcile(maya, actualBalance: 5000, date: now)
        let summary = MonthSummary(try f.rows(), containing: now, calendar: calendar)
        #expect(summary.income == 9000 && summary.fees == 84 && summary.spent == 184)
        #expect(MonthSummary(try f.rows(), containing: date(2027, 1, 1), calendar: calendar).isEmpty)
    }

    @Test func coinTradeMovesTheAccountAndExplainsARefusal() throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), eth = try f.asset("ethereum"), maya = try f.account("Maya")
        let fx = FXQuote(rate: 64, source: "Test", publishedAt: .now, fetchedAt: .now)
        let buy = CoinTradeModel(mode: .buy, asset: btc, fx: fx)
        #expect(!buy.canSave && !buy.hasInput)
        buy.amountText = "6400"; buy.quantityText = "0.002"; buy.feeText = "1"; buy.feeCurrency = .usd; buy.account = maya; buy.rateText = "65"
        #expect(buy.rateGap == 1 && buy.projectedBalance == -6465)
        #expect(buy.canSave && buy.save(with: f.ledger))
        #expect(maya.balance == -6465 && !btc.isWatchlistOnly)

        let sell = CoinTradeModel(mode: .sell, asset: btc, fx: fx)
        sell.amountText = "1"; sell.quantityText = "1"
        #expect(!sell.save(with: f.ledger) && sell.errorMessage != nil && btc.quantity == d("0.002"))

        let swap = CoinTradeModel(mode: .convert, asset: btc, fx: fx)
        swap.quantityText = "0.001"; swap.toAsset = eth; swap.toQuantityText = "0.03"
        #expect(!swap.canSave) // No price yet, so the value has to be typed.
        btc.currentPriceUSD = 50_000
        #expect(swap.canSave && swap.conversionValueUSD == 50 && swap.save(with: f.ledger))
        #expect(eth.quantity == d("0.03") && btc.quantity == d("0.001"))
        let sample = FXQuote(rate: 64, source: "Sample", publishedAt: .now, fetchedAt: .now, isSample: true)
        #expect(CoinTradeModel(mode: .buy, asset: btc, fx: sample).rateText.isEmpty)
    }
}
