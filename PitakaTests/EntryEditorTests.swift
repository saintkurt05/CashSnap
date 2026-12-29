import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct EntryEditorTests {
    private func edit(_ row: Pitaka.Transaction, in f: Fixture) -> EntryEditorModel { EntryEditorModel(row: row, ledger: f.ledger) }

    @Test func aTypoIsFixedInPlaceAndTheRestIsKept() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), category = try #require(AppDefaults.categories.first { $0.kind == .expense })
        let row = try f.ledger.save(TransactionDraft(type: .expense, amount: 2500, account: cash, categoryID: category.id, note: "Luch", tags: ["work"], referenceNumber: "REF-1"))
        let id = row.id, created = row.createdAt, day = row.date
        let model = edit(row, in: f)
        #expect(!model.hasChanges && !model.canSave)
        model.fields.amount = "250"
        model.fields.note = "Lunch"
        #expect(model.projectedBalances.map(\.balance) == [-250])
        #expect(cash.balance == -2500)
        #expect(model.save(with: f.ledger))
        #expect(cash.balance == -250)
        let saved = try #require(try f.rows().first)
        #expect(try f.rows().count == 1 && saved.id == id && saved.createdAt == created && saved.date == day)
        #expect(saved.note == "Lunch" && saved.tags == ["work"] && saved.referenceNumber == "REF-1" && saved.categoryID == category.id)
    }

    @Test func switchingTypeAsksForWhatIsMissing() throws {
        let f = try Fixture()
        let bank = try f.account("Landbank"), gcash = try f.account("GCash"), category = try #require(AppDefaults.categories.first { $0.kind == .expense })
        let row = try f.ledger.save(TransactionDraft(type: .expense, amount: 500, account: bank, categoryID: category.id))
        let model = edit(row, in: f)
        model.select(.income)
        #expect(model.fields.categoryID == nil && !model.canSave)
        model.select(.expense)
        #expect(model.fields.categoryID == category.id)
        model.select(.transfer)
        #expect(!model.canSave)
        model.fields.destination = bank
        #expect(!model.canSave)
        model.fields.destination = gcash
        model.fields.fee = "15"
        #expect(model.projectedBalances.map(\.balance) == [-515, 500])
        #expect(model.save(with: f.ledger))
        #expect(bank.balance == -515 && gcash.balance == 500 && row.type == .transfer && row.categoryID == nil)
    }

    @Test func unreadableNumbersCannotBeSaved() throws {
        let f = try Fixture()
        let row = try f.ledger.save(TransactionDraft(type: .income, amount: 100, account: try f.account("Cash")))
        let model = edit(row, in: f)
        for text in ["", "0", "-5", "12a"] { model.fields.amount = text; #expect(!model.canSave && !model.save(with: f.ledger)) }
        #expect(row.amount == 100)
    }

    @Test func aBillPaymentKeepsItsBillAndPeriod() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya")
        var draft = BillDraft()
        draft.name = "Rent"; draft.amount = 5000; draft.fundingAccount = cash
        try f.ledger.save(draft)
        let bill = try #require(try f.context.fetch(FetchDescriptor<RecurringBill>()).first)
        let row = try f.ledger.save(TransactionDraft(type: .recurringBill, amount: 5000, account: cash, bill: bill, billPeriodKey: "2026-12", fxRateUsed: 58))
        let model = edit(row, in: f)
        #expect(model.types.isEmpty)
        model.fields.amount = "5200"
        model.fields.account = maya
        #expect(model.save(with: f.ledger))
        #expect(cash.balance == 0 && maya.balance == -5200)
        #expect(row.bill?.id == bill.id && row.billPeriodKey == "2026-12" && row.fxRateUsed == 58)
    }

    @Test func aCoinTradeRecalculatesItsHoldingAndKeepsTheMarketRate() throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), eth = try f.asset("ethereum")
        let buy = try f.buy(btc, php: "6400", qty: "0.02", fee: "1", feeIn: .usd)
        var model = edit(buy, in: f)
        model.fields.quantity = "0.002"
        #expect(model.save(with: f.ledger))
        #expect(btc.quantity == d("0.002") && btc.averageBuyPriceUSD == 50_000)
        #expect(buy.marketFXRate == 63 && buy.feeAmount == 1 && buy.feeCurrency == .usd)
        // The wrong coin.
        model = edit(buy, in: f)
        model.fields.asset = eth
        #expect(model.save(with: f.ledger))
        #expect(btc.quantity == 0 && btc.isWatchlistOnly && eth.quantity == d("0.002"))
        // Coins already sold can't be edited away, and the reason is shown.
        _ = try f.sell(eth, php: "6400", qty: "0.002")
        model = edit(buy, in: f)
        model.fields.quantity = "0.001"
        #expect(!model.save(with: f.ledger) && model.errorMessage != nil)
        #expect(buy.assetQuantity == d("0.002"))
    }

    @Test func aConversionIsCorrectedOnBothSides() throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), sol = try f.asset("solana"), eth = try f.asset("ethereum")
        _ = try f.buy(eth, php: "6400", qty: "2", daysAgo: 3)
        try f.ledger.convert(ConversionDraft(from: eth, fromQuantity: 1, to: btc, toQuantity: d("0.01"), valueUSD: 50, fxRate: 64, feeAmount: d("0.0001"), note: "Swap"))
        let halves = try f.rows().filter { $0.linkID != nil }, link = halves[0].linkID
        // Either half opens the same thing.
        for half in halves {
            let model = edit(half, in: f)
            #expect(model.kind == .conversion && model.fields.quantity == "1" && model.fields.amount == "50" && model.fields.fee == Format.editable(d("0.0001")))
        }
        let model = edit(halves[0], in: f)
        model.fields.quantity = "3"
        #expect(!model.save(with: f.ledger) && model.errorMessage != nil)
        #expect(eth.quantity == 1 && btc.quantity == d("0.0099"))
        model.fields.quantity = Format.editable(d("0.5"))
        model.fields.toAsset = sol
        #expect(model.save(with: f.ledger))
        #expect(eth.quantity == d("1.5") && sol.quantity == d("0.0099") && btc.quantity == 0 && btc.isWatchlistOnly)
        let after = try f.rows().filter { $0.linkID == link }
        #expect(after.count == 2 && after.allSatisfy { $0.note == "Swap" && $0.amount == 3200 })
        #expect(throws: LedgerError.notEditable) { try f.ledger.save(TransactionDraft(type: .cryptoBuy, amount: 1), editing: after[0]) }
    }

    @Test func aMistypedReconcileChangesOnlyTheGap() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        try f.ledger.save(TransactionDraft(type: .income, amount: 500, account: maya))
        let row = try f.ledger.reconcile(maya, actualBalance: 4625)
        try f.ledger.save(TransactionDraft(type: .expense, amount: 100, account: maya))
        let model = edit(row, in: f)
        model.fields.amount = Format.editable(d("462.5"))
        #expect(model.projectedBalances.map(\.balance) == [d("362.5")])
        #expect(model.save(with: f.ledger))
        #expect(maya.balance == d("362.5") && row.amount == d("-37.5") && row.previousBalance == 500 && row.reconciledBalance == d("462.5"))
        let again = edit(row, in: f)
        again.fields.amount = "500"
        #expect(!again.save(with: f.ledger) && again.errorMessage != nil)
        #expect(row.amount == d("-37.5"))
    }

    @Test func anEntryDeletedMeanwhileIsNotBroughtBack() throws {
        let f = try Fixture()
        let row = try f.ledger.save(TransactionDraft(type: .income, amount: 100, account: try f.account("Cash")))
        let model = edit(row, in: f)
        model.fields.amount = "200"
        try f.ledger.delete(row)
        #expect(!model.save(with: f.ledger) && model.errorMessage != nil)
        #expect(try f.rows().isEmpty)
    }

    @Test func anUntouchedNumberKeepsEveryDigit() throws {
        let f = try Fixture()
        let long = d("0.12345678901234567891234")
        let row = try f.buy(try f.asset("bitcoin"), php: "6400", qty: "0.12345678901234567891234")
        let model = edit(row, in: f)
        model.fields.note = "Fixed"
        #expect(model.save(with: f.ledger))
        #expect(row.assetQuantity == long && row.note == "Fixed")
    }
}
