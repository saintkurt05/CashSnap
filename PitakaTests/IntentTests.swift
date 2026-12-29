import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct IntentTests {
    let food = AppDefaults.categories.first { $0.kind == .expense }!
    let income = AppDefaults.categories.first { $0.kind == .income }

    private func logger(_ f: Fixture, hiding key: String? = nil) throws -> ExpenseLogger {
        let defaults = try #require(UserDefaults(suiteName: "IntentTests-\(UUID().uuidString)"))
        if let key { defaults.set(true, forKey: key) }
        return ExpenseLogger(context: f.context, defaults: defaults)
    }

    @Test func logsExactlyAndSaysWhatAndWhere() throws {
        let f = try Fixture()
        let bank = try f.account("Landbank")
        let answer = try logger(f).log(d("120.10"), categoryID: food.id, accountID: bank.id, note: "  Lunch ")
        let row = try #require(try f.rows().first)
        #expect(row.type == .expense && row.amount == d("120.10") && row.categoryID == food.id && row.note == "Lunch")
        #expect(bank.balance == d("-120.10"))
        #expect(answer.contains(Format.money(d("120.10"))) && answer.contains(bank.name) && answer.contains(food.name))
    }

    @Test func withoutAnAccountUsesTheLastOneForThatCategory() throws {
        let f = try Fixture()
        let gcash = try f.account("GCash"), maya = try f.account("Maya")
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: .now - 300, account: maya, categoryID: food.id))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: .now - 200, account: gcash, categoryID: food.id))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, date: .now - 100, account: maya))
        _ = try logger(f).log(50, categoryID: food.id)
        #expect(gcash.balance == -51)
    }

    @Test(arguments: [true, false]) func aLockedOrPrivateAnswerGivesNothingAway(isLock: Bool) throws {
        let f = try Fixture()
        let logger = try logger(f, hiding: isLock ? AppLock.storageKey : PrivacyMode.storageKey), bank = try f.account("Landbank")
        let answer = try logger.log(987, categoryID: food.id, accountID: bank.id)
        let question = try #require(logger.currencyQuestion(for: 987, code: "XTS"))
        #expect(bank.balance == -987)
        #expect(answer.contains(food.name) && !answer.contains("987") && !answer.contains(bank.name) && !question.contains("987"))
    }

    @Test func anotherCurrencyIsAskedAboutAndTheBaseOneIsNot() throws {
        let logger = try logger(try Fixture())
        #expect(logger.currencyQuestion(for: 250, code: AppDefaults.baseCurrencyCode) == nil)
        #expect(try #require(logger.currencyQuestion(for: 250, code: "XTS")).contains(Format.money(250)))
    }

    @Test func refusalsWriteNothingAndReadAsSentences() throws {
        let f = try Fixture()
        let logger = try logger(f), maya = try f.account("Maya")
        try f.ledger.addAccount(name: "Pocket", kind: .eWallet, parent: maya)
        #expect(throws: LogExpenseError.refused(.amountRequired)) { try logger.log(0, categoryID: food.id) }
        #expect(throws: LogExpenseError.categoryMissing) { try logger.log(5, categoryID: "gone") }
        if let income { #expect(throws: LogExpenseError.categoryMissing) { try logger.log(5, categoryID: income.id) } }
        // A container and a deleted account are both unusable, and never swapped for another one.
        #expect(throws: LogExpenseError.accountMissing) { try logger.log(5, categoryID: food.id, accountID: maya.id) }
        #expect(throws: LogExpenseError.accountMissing) { try logger.log(5, categoryID: food.id, accountID: UUID()) }
        #expect(try f.rows().isEmpty)
        #expect(String(localized: LogExpenseError.refused(.amountRequired).localizedStringResource) == LedgerError.amountRequired.errorDescription)

        let empty = try AppStore.makeContainer(inMemory: true)
        #expect(throws: LogExpenseError.noAccount) { try ExpenseLogger(context: empty.mainContext).log(5, categoryID: food.id) }
    }

    @Test func pickersOfferExpenseCategoriesAndPostableAccounts() async throws {
        #expect(try await ExpenseCategoryQuery().suggestedEntities().map(\.id) == AppDefaults.categories.filter { $0.kind == .expense }.map(\.id))
        #expect(try await ExpenseCategoryQuery().entities(for: [food.id, "gone"]).map(\.name) == [food.name])

        let f = try Fixture()
        try f.ledger.addAccount(name: "Pocket", kind: .eWallet, parent: try f.account("Maya"))
        try AccountLifecycleService(context: f.context).archive(try f.account("GCash"))
        #expect(try AccountEntity.postable(in: f.context).map(\.name) == ["Cash", "Pocket", "Landbank"])
        #expect(try AccountEntity.postable(in: f.context, matching: "maya").map(\.name) == ["Pocket"])
    }
}
