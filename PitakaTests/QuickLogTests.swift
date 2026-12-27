import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct QuickLogTests {
    private func model(_ f: Fixture, _ mode: QuickLogModel.Mode = .expense, account: Account? = nil, locale: String = "en_PH", fx: FXQuote? = nil) throws -> QuickLogModel {
        let model = QuickLogModel(mode: mode, account: account, locale: Locale(identifier: locale))
        model.prepare(accounts: try f.context.fetch(FetchDescriptor<Account>()), history: try f.rows(),
                      assets: try f.context.fetch(FetchDescriptor<AssetHolding>(sortBy: [SortDescriptor(\.sortOrder)])), fx: fx)
        return model
    }
    private func type(_ text: String, into model: QuickLogModel) {
        for character in text { model.press(character == "." ? .separator : .digit(Int(String(character))!)) }
    }

    @Test(arguments: ["en_PH", "de_DE"]) func padTypesMoneyAndStopsAtTwoDecimals(locale: String) throws {
        let model = try model(try Fixture(), locale: locale)
        type("001250.5.09", into: model)
        #expect(model.amount == d("1250.50"))
        #expect(model.display(.amount) == (locale == "de_DE" ? "1.250,50" : "1,250.50"))
        model.press(.delete); model.press(.delete)
        #expect(model.amount == 1250 && model.display(.amount) == (locale == "de_DE" ? "1.250," : "1,250."))
        model.clear()
        type(".5", into: model)
        #expect(model.amount == d("0.5"))
        model.clear(); type("9999999999", into: model)
        #expect(model.amount == 999_999_999)
    }

    @Test func remembersTheAccountForEachCategory() throws {
        let f = try Fixture()
        let ids = AppDefaults.categories.filter { $0.kind == .expense }.map(\.id)
        let gcash = try f.account("GCash"), maya = try f.account("Maya"), cash = try f.account("Cash")
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: .now.addingTimeInterval(-300), account: maya, categoryID: ids[0]))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: .now.addingTimeInterval(-200), account: gcash, categoryID: ids[0]))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: .now.addingTimeInterval(-100), account: maya, categoryID: ids[1]))

        let model = try model(f)
        #expect(model.account?.id == maya.id && model.missing == "Enter an amount")
        type("120", into: model)
        #expect(model.missing == "Choose a category")
        model.select(categoryID: ids[0])
        #expect(model.account?.id == gcash.id && model.missing == nil)
        // An account chosen by hand wins over memory.
        model.select(account: cash)
        model.select(categoryID: ids[1])
        #expect(model.account?.id == cash.id && model.overdraws)
        #expect(model.save(with: f.ledger) && cash.balance == -120)
    }

    @Test func transferTakesPresetAndCustomFeesFromTheSource() throws {
        let f = try Fixture()
        let bank = try f.account("Landbank"), gcash = try f.account("GCash")
        let first = try model(f, .transfer, account: bank)
        type("500", into: first)
        first.select(fee: .preset(15))
        #expect(first.missing == "Choose both accounts")
        first.destination = gcash
        #expect(first.save(with: f.ledger) && bank.balance == -515 && gcash.balance == 500)

        // The same pair is offered again, and a custom fee uses the pad.
        let second = try model(f, .transfer)
        #expect(second.account?.id == bank.id && second.destination?.id == gcash.id)
        type("100", into: second)
        second.select(fee: .custom)
        type("7.5", into: second)
        #expect(second.amount == 100 && second.save(with: f.ledger) && bank.balance == d("-622.5"))
        #expect(MonthSummary(try f.rows()).fees == d("22.5"))

        // Leaving Transfer drops its fee.
        second.select(.income)
        #expect(second.feeAmount == 0 && second.field == .amount)
    }

    @Test func cryptoUsesTheLiveRateOrTheOneTyped() throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin")
        let sample = FXQuote(rate: 64, source: "Sample", publishedAt: .now, fetchedAt: .now, isSample: true)
        #expect(try model(f, .crypto, fx: sample).value(.rate) == 0)

        let model = try model(f, .crypto, fx: FXQuote(rate: 64, source: "Test", publishedAt: .now, fetchedAt: .now))
        #expect(model.asset?.id == btc.id && model.value(.rate) == 64)
        type("6500", into: model)
        model.focus(.quantity); type("0.00200001", into: model)
        model.focus(.rate); type("65", into: model)
        #expect(model.value(.rate) == 65 && model.save(with: f.ledger))
        let row = try #require(try f.rows().first)
        #expect(btc.quantity == d("0.00200001") && row.fxRateUsed == 65 && row.marketFXRate == 64)

        model.isSelling = true
        model.focus(.quantity); model.clear(); type("9", into: model)
        #expect(!model.save(with: f.ledger) && model.errorMessage != nil)
    }
}
