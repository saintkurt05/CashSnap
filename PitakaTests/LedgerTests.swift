import Foundation
import SwiftData
import Testing
@testable import Pitaka

func d(_ text: String) -> Decimal { Decimal(string: text)! }

@MainActor
struct Fixture {
    let container: ModelContainer
    let context: ModelContext
    let ledger: LedgerService

    init() throws {
        container = try AppStore.makeContainer(inMemory: true)
        context = container.mainContext
        ledger = LedgerService(context: context)
        // Fixed accounts, so these tests pass whatever a fork puts in AppDefaults.
        for (name, kind) in [("Cash", AccountKind.cash), ("Maya", .eWallet), ("GCash", .eWallet), ("Landbank", .bank)] {
            try ledger.addAccount(name: name, kind: kind)
        }
        for (id, symbol) in [("bitcoin", "BTC"), ("ethereum", "ETH"), ("solana", "SOL")] {
            try ledger.watch(coinID: id, symbol: symbol, name: symbol)
        }
    }
    func account(_ name: String) throws -> Account { try #require(try context.fetch(FetchDescriptor<Account>()).first { $0.name == name }) }
    func asset(_ id: String) throws -> AssetHolding { try #require(try context.fetch(FetchDescriptor<AssetHolding>()).first { $0.coinID == id }) }
    func rows() throws -> [Pitaka.Transaction] { try context.fetch(FetchDescriptor<Pitaka.Transaction>()) }
    func buy(_ coin: AssetHolding, php: String, qty: String, daysAgo: Int = 1, from: Account? = nil, fee: String? = nil,
             feeIn: FeeCurrency = .base, rate: String = "64") throws -> Pitaka.Transaction {
        try ledger.save(TransactionDraft(type: .cryptoBuy, amount: d(php), date: .now.addingTimeInterval(-86400 * Double(daysAgo)),
                                         account: from, asset: coin, assetQuantity: d(qty), feeAmount: fee.map(d), feeCurrency: feeIn,
                                         fxRateUsed: d(rate), marketFXRate: 63))
    }
    func sell(_ coin: AssetHolding, php: String, qty: String, daysAgo: Int = 0, to: Account? = nil) throws -> Pitaka.Transaction {
        try ledger.save(TransactionDraft(type: .cryptoSell, amount: d(php), date: .now.addingTimeInterval(-86400 * Double(daysAgo)),
                                         account: to, asset: coin, assetQuantity: d(qty), fxRateUsed: 64, marketFXRate: 64))
    }
}

@MainActor
@Suite struct LedgerTests {
    @Test func expenseIncomeAndTransferMoveBalancesIncludingFees() throws {
        let f = try Fixture()
        let bank = try f.account("Landbank"), gcash = try f.account("GCash")
        try f.ledger.save(TransactionDraft(type: .income, amount: 1000, account: bank))
        let transfer = try f.ledger.save(TransactionDraft(type: .transfer, amount: 300, account: bank, destinationAccount: gcash, feeAmount: 15))
        try f.ledger.save(TransactionDraft(type: .expense, amount: d("50.25"), account: gcash))
        #expect(bank.balance == 685)
        #expect(gcash.balance == d("249.75"))
        try f.ledger.delete(transfer)
        #expect(bank.balance == 1000)
        #expect(gcash.balance == d("-50.25"))
    }

    @Test func editingMovesTheEffectToTheNewAccount() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya")
        let row = try f.ledger.save(TransactionDraft(type: .expense, amount: 100, account: cash))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 80, account: maya), editing: row)
        #expect(cash.balance == 0 && maya.balance == -80)
        #expect(try f.rows().count == 1)
    }

    @Test func reconcileAddsAnAuditRowInsteadOfOverwriting() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        try f.ledger.save(TransactionDraft(type: .income, amount: 500, account: maya))
        let row = try f.ledger.reconcile(maya, actualBalance: d("462.50"), note: "Fee I missed")
        #expect(maya.balance == d("462.50"))
        #expect(row.type == .adjustment && row.amount == d("-37.50"))
        #expect(row.previousBalance == 500 && row.reconciledBalance == d("462.50"))
        #expect(throws: LedgerError.noDifference) { try f.ledger.reconcile(maya, actualBalance: d("462.50")) }
        #expect(throws: LedgerError.notEditable) { try f.ledger.save(TransactionDraft(type: .expense, amount: 1, account: maya), editing: row) }
    }

    @Test func buyingMakesACoinOwnedAndSellingOutReturnsItToTheWatchlist() throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), maya = try f.account("Maya")
        _ = try f.buy(btc, php: "6400", qty: "0.002", daysAgo: 3, from: maya, fee: "20")
        _ = try f.buy(btc, php: "12800", qty: "0.002", daysAgo: 2, from: maya, fee: "1", feeIn: .usd)
        #expect(!btc.isWatchlistOnly)
        #expect(btc.quantity == d("0.004") && btc.averageBuyPriceUSD == 75000)
        #expect(maya.transactions.count == 2)
        #expect(maya.transactions.map(\.sourceAccountDelta).sorted() == [-12864, -6420])
        #expect(maya.balance == -19284)
        _ = try f.sell(btc, php: "20480", qty: "0.004", to: maya)
        #expect(btc.isWatchlistOnly && btc.quantity == 0)
        #expect(btc.realizedPnLUSD == 20)
    }

    @Test func tokenFeeReducesCoinsNotPesos() throws {
        let f = try Fixture()
        let sol = try f.asset("solana"), maya = try f.account("Maya")
        let row = try f.buy(sol, php: "6400", qty: "2", from: maya, fee: "0.01", feeIn: .token)
        #expect(sol.quantity == d("1.99"))
        #expect(maya.balance == -6400)
        #expect(row.feeInBase == 32)
    }

    @Test func refusesToSellOrEditPastWhatWasHeld() throws {
        let f = try Fixture()
        let eth = try f.asset("ethereum")
        let first = try f.buy(eth, php: "6400", qty: "1", daysAgo: 5)
        _ = try f.sell(eth, php: "6400", qty: "0.8", daysAgo: 1)
        #expect(throws: LedgerError.self) { try f.sell(eth, php: "6400", qty: "0.5") }
        #expect(throws: LedgerError.self) { try f.sell(eth, php: "640", qty: "0.1", daysAgo: 9) }
        #expect(throws: LedgerError.self) { try f.ledger.delete(first) }
        #expect(try f.rows().count == 2)
        #expect(eth.quantity == d("0.2"))
    }

    @Test func conversionIsLinkedAndDeletesAsAPair() throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin")
        let usdt = try f.ledger.watch(coinID: "tether", symbol: "usdt", name: "Tether")
        _ = try f.buy(usdt, php: "6400", qty: "100", daysAgo: 2)
        try f.ledger.convert(ConversionDraft(from: usdt, fromQuantity: 50, to: btc, toQuantity: d("0.001"), valueUSD: 50, fxRate: 64, feeAmount: d("0.0001")))
        #expect(usdt.quantity == 50 && btc.quantity == d("0.0009"))
        let half = try #require(try f.rows().first { $0.linkID != nil })
        try f.ledger.delete(half)
        #expect(usdt.quantity == 100 && btc.quantity == 0 && btc.isWatchlistOnly)
        #expect(try f.rows().count == 1)
        #expect(throws: LedgerError.self) {
            try f.ledger.convert(ConversionDraft(from: usdt, fromQuantity: 500, to: btc, toQuantity: 1, valueUSD: 500, fxRate: 64))
        }
        #expect(try f.rows().count == 1)
    }

    @Test func accountsWithHistoryCannotBeDeletedOrArchivedWithMoneyIn() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya")
        try f.ledger.save(TransactionDraft(type: .income, amount: 10, account: cash))
        #expect(throws: LedgerError.accountInUse) { try f.ledger.delete(cash) }
        #expect(throws: LedgerError.accountNotEmpty(balance: 10)) { try f.ledger.setArchived(true, cash) }
        try f.ledger.delete(maya)
        #expect(try f.context.fetchCount(FetchDescriptor<Account>()) == 3)
    }

    @Test func pocketsRollUpAndContainersRefusePostings() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), cash = try f.account("Cash")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .cash, parent: maya)
        let savings = try f.ledger.addAccount(name: "Savings", kind: .cash, isSpendable: false, parent: maya)
        try f.ledger.save(TransactionDraft(type: .income, amount: 700, account: wallet))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 200, account: wallet, destinationAccount: savings, feeAmount: 15))
        #expect(wallet.kind == .eWallet && maya.sortedPockets.map(\.name) == ["Wallet", "Savings"])
        #expect(maya.balance == 685 && maya.spendableBalance == 485 && savings.balance == 200)
        #expect(throws: LedgerError.useAPocket(name: "Maya")) { try f.ledger.save(TransactionDraft(type: .expense, amount: 1, account: maya)) }
        #expect(throws: LedgerError.useAPocket(name: "Maya")) { try f.ledger.reconcile(maya, actualBalance: 1) }
        #expect(throws: LedgerError.accountInUse) { try f.ledger.delete(maya) }
        #expect(throws: LedgerError.cannotHoldPockets(name: "Wallet")) { try f.ledger.addAccount(name: "X", kind: .bank, parent: wallet) }
        try f.ledger.save(TransactionDraft(type: .income, amount: 5, account: cash))
        #expect(throws: LedgerError.cannotHoldPockets(name: "Cash")) { try f.ledger.addAccount(name: "X", kind: .bank, parent: cash) }
    }

    @Test func aBillCannotBeLoggedTwiceForOnePeriod() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        let bill = RecurringBill(name: "Claude Pro", category: .subscription, amount: 20, currencyCode: "USD", dueDay: 5)
        f.context.insert(bill)
        func draft(_ key: String) -> TransactionDraft {
            TransactionDraft(type: .recurringBill, amount: 1280, account: maya, bill: bill, billPeriodKey: key, fxRateUsed: 64)
        }
        let row = try f.ledger.save(draft("2026-12"))
        #expect(row.fxRateUsed == 64 && row.title == "Claude Pro" && maya.balance == -1280)
        #expect(throws: LedgerError.billAlreadyLogged(name: "Claude Pro")) { try f.ledger.save(draft("2026-12")) }
        try f.ledger.save(draft("2026-12"), editing: row)
        try f.ledger.save(draft("2027-01"))
        #expect(maya.balance == -2560)
        f.context.delete(bill)
        try f.context.save()
        #expect(try f.rows().count == 2 && maya.balance == -2560)
    }

    @Test func storageKeepsEighteenDecimals() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        let exact = d("98765432.123456789012345678")
        do {
            let context = ModelContext(try AppStore.makeContainer(url: url))
            let coin = AssetHolding(coinID: "x", symbol: "x", name: "X"); coin.quantity = exact
            context.insert(coin); try context.save()
        }
        let context = ModelContext(try AppStore.makeContainer(url: url))
        #expect(try context.fetch(FetchDescriptor<AssetHolding>()).first?.quantity == exact)
    }
}
