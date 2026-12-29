import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct DebtLedgerTests {
    @MainActor private struct World {
        let f: Fixture
        let debts: DebtLedgerService
        init() throws {
            f = try Fixture()
            debts = DebtLedgerService(context: f.context)
            for name in ["Cash", "Maya", "GCash"] { try f.ledger.reconcile(try f.account(name), actualBalance: 10_000) }
        }
        func balance(_ name: String) throws -> Decimal { try f.account(name).balance }
        func totals() throws -> LedgerTotals { LedgerTotals(try f.rows()) }
        func people() throws -> [DebtPerson] { try f.context.fetch(FetchDescriptor<DebtPerson>()) }
        func person(_ name: String) throws -> DebtPerson { try #require(try people().first { $0.displayName == name }) }
        func entries() throws -> [DebtEntry] { try f.context.fetch(FetchDescriptor<DebtEntry>()) }
        func safePool() throws -> Decimal {
            SafeToSpendCalculator(payday: .kinsenas, buffer: 0).snapshot(accounts: try f.context.fetch(FetchDescriptor<Account>()), bills: [], rate: nil).safePool
        }
        @discardableResult func lend(_ amount: Decimal, to name: String = "Juan", from account: String? = "GCash", reason: String = "Samgyup split", daysAgo: Double = 0) throws -> DebtEntry {
            try debts.save(DebtDraft(personName: name, amount: amount, reason: reason, date: .now.addingTimeInterval(-86_400 * daysAgo), account: try account.map { try f.account($0) }))
        }
    }

    // MARK: Lending

    @Test func lendingLeavesTheAccountButIsNotSpendingOrSpendable() throws {
        let w = try World(), safe = try w.safePool()
        let entry = try w.lend(1_000)
        #expect(try w.balance("GCash") == 9_000)
        #expect(try w.totals().spent == 0 && w.totals().income == 0)
        // Only what left the account is gone. The IOU adds nothing back.
        #expect(try w.safePool() == safe - 1_000)
        let row = try #require(try w.f.rows().first { $0.type == .loanGiven })
        #expect(row.debtEntryID == entry.id && entry.sourceTransactionID == row.id && row.title == "Lent to Juan, Samgyup split")
        let accounts = try w.f.context.fetch(FetchDescriptor<Account>()), owed = DebtSummary(try w.people()).total
        let worth = NetWorth(accounts: accounts, coins: CryptoSummary([]), rate: nil, owedToYou: owed)
        #expect(owed == 1_000 && worth.total() == 29_000 && worth.total(countingOwed: true) == 30_000)
    }

    @Test func recordOnlyChangesNoBalance() throws {
        let w = try World(), rows = try w.f.rows().count
        let entry = try w.lend(3_000, from: nil)
        #expect(try w.f.rows().count == rows && w.balance("GCash") == 10_000 && w.balance("Cash") == 10_000)
        #expect(entry.remainingAmount == 3_000 && entry.sourceTransactionID == nil)
    }

    @Test func borrowingIsNotIncomeAndPayingBackIsNotSpending() throws {
        let w = try World()
        let entry = try w.debts.save(DebtDraft(direction: .iOwe, personName: "Kuya Ben", amount: 800, account: try w.f.account("Cash")))
        #expect(try w.balance("Cash") == 10_800)
        try w.debts.repay(entry, amount: 800, account: try w.f.account("Maya"))
        #expect(try w.balance("Maya") == 9_200 && w.totals().spent == 0 && w.totals().income == 0 && entry.isSettled)
        #expect(DebtSummary(try w.people()).total == 0)
    }

    @Test func oneNameIsOnePersonWhateverItsCase() throws {
        let w = try World()
        try w.lend(100, to: "Juan"); try w.lend(200, to: " juan ")
        #expect(try w.people().count == 1 && w.person("Juan").remaining(.owedToMe) == 300)
    }

    // MARK: Repaying

    @Test func aPartialRepaymentToAnotherAccountIsNotIncome() throws {
        let w = try World(), entry = try w.lend(1_500, from: "Cash")
        #expect(try w.balance("Cash") == 8_500)
        try w.debts.repay(entry, amount: 500, account: try w.f.account("Maya"))
        #expect(entry.remainingAmount == 1_000 && entry.paidAmount == 500 && !entry.isSettled)
        #expect(try w.balance("Maya") == 10_500 && w.balance("Cash") == 8_500 && w.totals().income == 0)
        #expect(throws: LedgerError.tooMuchPaid(remaining: 1_000)) { try w.debts.repay(entry, amount: 1_001, account: nil) }
        try w.debts.repay(entry, amount: 1_000, account: nil)
        #expect(entry.isSettled && entry.remainingAmount == 0)
        #expect(try w.balance("Maya") == 10_500)
    }

    @Test func removingARepaymentOwesItAgain() throws {
        let w = try World(), entry = try w.lend(600)
        let payment = try w.debts.repay(entry, amount: 600, account: try w.f.account("Maya"))
        #expect(entry.isSettled)
        try w.debts.delete(payment)
        #expect(!entry.isSettled && entry.remainingAmount == 600)
        #expect(try w.balance("Maya") == 10_000)
        // The same from Activity.
        try w.debts.repay(entry, amount: 200, account: try w.f.account("Maya"))
        try w.f.ledger.delete(try #require(try w.f.rows().first { $0.type == .loanRepayment }))
        #expect(entry.remainingAmount == 600 && entry.payments.isEmpty)
    }

    @Test func writingOffMovesNoMoney() throws {
        let w = try World(), entry = try w.lend(150), rows = try w.f.rows().count
        try w.debts.setForgiven(true, entry)
        #expect(try entry.isSettled && entry.isForgiven && DebtSummary(w.people()).total == 0)
        #expect(try w.balance("GCash") == 9_850 && w.f.rows().count == rows && w.totals().income == 0)
        try w.debts.setForgiven(false, entry)
        #expect(try !entry.isSettled && DebtSummary(w.people()).total == 150)
    }

    // MARK: Splitting

    @discardableResult private func dinner(_ w: World, shares: [DebtShare]) throws -> Pitaka.Transaction {
        let food = try #require(AppDefaults.categories.first { $0.kind == .expense })
        return try w.debts.split(TransactionDraft(type: .expense, amount: 2_400, account: try w.f.account("GCash"), categoryID: food.id, note: "Dinner"), shares: shares)
    }

    @Test func aSharedBillCountsOnlyYourShare() throws {
        let w = try World()
        let row = try dinner(w, shares: ["Juan", "Ate Mia", "Paolo"].map { DebtShare(name: $0, amount: 600) })
        #expect(try w.balance("GCash") == 7_600 && w.totals().spent == 600)
        let review = MonthReview(try w.f.rows(), month: .now)
        #expect(review.topCategories.first?.amount == 600)
        let export = SnapshotExport(transactions: try w.f.rows(), bills: [], rate: nil, period: .thisMonth)
        #expect(export.months.last?.spendingByCategory.first?.amount == "600.00")
        let entries = try w.entries()
        #expect(entries.count == 3 && entries.allSatisfy { $0.principalAmount == 600 && $0.sourceTransactionID == row.id && $0.reason == "Dinner" })
        #expect(DebtSummary(try w.people()).total == 1_800)

        // Repaid shares never become income, and a removed share becomes your own spending.
        try w.debts.repay(try #require(w.person("Juan").open(.owedToMe).first), amount: 600, account: try w.f.account("Maya"))
        #expect(try w.totals().income == 0 && w.totals().spent == 600)
        try w.debts.delete(try #require(w.person("Paolo").entries.first))
        #expect(try w.totals().spent == 1_200 && w.balance("GCash") == 7_600)
        #expect(throws: LedgerError.debtHasPayments) { try w.f.ledger.delete(row) }
    }

    @Test func sharesCantExceedTheBill() throws {
        let w = try World(), rows = try w.f.rows().count
        #expect(throws: LedgerError.sharesTooLarge(total: 2_400)) { try dinner(w, shares: [DebtShare(name: "Juan", amount: 2_401)]) }
        #expect(try w.f.rows().count == rows && w.entries().isEmpty)
        try dinner(w, shares: [DebtShare(name: "Juan", amount: 1_000)])
        let entry = try #require(try w.entries().first)
        #expect(throws: LedgerError.sharesTooLarge(total: 2_400)) { try w.debts.save(DebtDraft(personName: "Juan", amount: 2_500), editing: entry) }
        #expect(entry.principalAmount == 1_000)
        try w.debts.save(DebtDraft(personName: "Juan", amount: 1_200), editing: entry)
        #expect(try w.totals().spent == 1_200 && w.balance("GCash") == 7_600)
    }

    @Test func theLoggingSheetSplitsEvenlyAndKeepsOddCentavos() throws {
        let w = try World(), model = QuickLogModel(locale: Locale(identifier: "en_PH"))
        model.prepare(accounts: try w.f.context.fetch(FetchDescriptor<Account>()), history: [], assets: [], fx: nil)
        [1, 0, 0].forEach { model.press(.digit($0)) }
        model.select(categoryID: try #require(model.categories.first?.id))
        model.select(account: try w.f.account("GCash"))
        model.split = [.init(name: "Juan"), .init(name: "Paolo")]
        #expect(model.shares.map(\.amount) == [d("33.33"), d("33.33")] && model.ownShare == d("33.34"))
        model.split[0].amountText = "50"
        #expect(model.shares.map(\.amount) == [50, 25] && model.ownShare == 25)
        #expect(model.save(with: w.f.ledger))
        #expect(try w.totals().spent == 25 && w.balance("GCash") == 9_900)
        model.split[0].amountText = "101"
        #expect(model.missing != nil)
    }

    // MARK: Corrections

    @Test func editingEitherSideKeepsBothInStep() throws {
        let w = try World(), entry = try w.lend(1_000)
        let row = try #require(try w.f.rows().first { $0.type == .loanGiven })
        try w.debts.save(DebtDraft(personName: "Juan", amount: 1_200, reason: "Fare", account: try w.f.account("Cash")), editing: entry)
        #expect(try row.amount == 1_200 && w.balance("GCash") == 10_000 && w.balance("Cash") == 8_800)

        let editor = EntryEditorModel(row: row, ledger: w.f.ledger)
        #expect(editor.types.isEmpty)
        editor.fields.amount = "900"
        #expect(editor.save(with: w.f.ledger) && entry.principalAmount == 900)
        try w.debts.repay(entry, amount: 400, account: try w.f.account("Maya"))
        let lower = EntryEditorModel(row: row, ledger: w.f.ledger)
        lower.fields.amount = "399"
        #expect(!lower.save(with: w.f.ledger) && row.amount == 900 && entry.principalAmount == 900)

        let repaid = EntryEditorModel(row: try #require(try w.f.rows().first { $0.type == .loanRepayment }), ledger: w.f.ledger)
        #expect(!repaid.takesFee)
        repaid.fields.amount = "900"
        #expect(repaid.save(with: w.f.ledger) && entry.isSettled)
        #expect(try w.balance("Maya") == 10_900)
        // Turning it into a record puts the money back.
        try w.debts.save(DebtDraft(personName: "Juan", amount: 900, account: nil), editing: entry)
        #expect(try w.balance("Cash") == 10_000 && entry.sourceTransactionID == nil)
    }

    @Test func deletingALoanGivesTheMoneyBack() throws {
        let w = try World(), entry = try w.lend(1_000)
        try w.debts.delete(entry)
        #expect(try w.balance("GCash") == 10_000 && w.entries().isEmpty)
        try w.lend(1_000)
        try w.f.ledger.delete(try #require(try w.f.rows().first { $0.type == .loanGiven }))
        #expect(try w.entries().isEmpty)
        // A loan row without an IOU can't be made.
        #expect(throws: LedgerError.notEditable) { try w.f.ledger.save(TransactionDraft(type: .loanGiven, amount: 1, account: try w.f.account("Cash"))) }
    }

    @Test func overdueStartsTheDayAfterThePromise() throws {
        let w = try World(), now = Date.now, calendar = Calendar.current
        func promised(_ days: Int) throws -> Int? {
            let entry = try w.lend(10, from: nil)
            entry.promisedDueDate = calendar.date(byAdding: .day, value: days, to: now)
            return entry.daysOverdue(now: now)
        }
        #expect(try promised(0) == nil && promised(1) == nil && promised(-1) == 1 && promised(-9) == 9)
        #expect(DebtSummary(try w.people(), now: now).overdueCount == 2)
    }

    @Test func theReminderSaysWhatIsLeft() throws {
        let w = try World(), entry = try w.lend(1_000)
        try w.debts.repay(entry, amount: 500, account: nil)
        #expect(entry.reminder.contains("Hey Juan") && entry.reminder.contains("\(Format.moneyWhole(1_000)) balance for Samgyup split"))
        #expect(entry.reminder.contains("(paid \(Format.moneyWhole(500)), remaining \(Format.moneyWhole(500)))"))
    }

    // MARK: Bank messages

    private static func maya(_ amount: String, from sender: String = "JUAN DELA CRUZ", reference: String = "7001234567890") -> String {
        "You have received PHP \(amount) from \(sender) in your Maya Wallet on 12-27-2026 4:28 PM. Ref. No. \(reference)."
    }
    private func processor(_ w: World) throws -> MessageIngestionProcessor {
        MessageIngestionProcessor(context: w.f.context, own: OwnAccounts(defaults: try #require(UserDefaults(suiteName: "DebtTests-\(UUID().uuidString)"))),
                                  parser: BankMessageParser(now: try Date("2026-12-28T04:00:00Z", strategy: .iso8601)))
    }
    private func ingest(_ text: String, _ processor: MessageIngestionProcessor) throws -> (row: Pitaka.Transaction, asks: UUID?) {
        guard case let .logged(row, _) = try processor.ingest(text) else { throw LedgerError.notEditable }
        return (row, OwnAccounts.person(of: row.id, in: processor.own.defaults.string(forKey: OwnAccounts.repaymentKey) ?? ""))
    }

    @Test func aMayaMessageFindsThePersonByAliasButAppliesNothing() throws {
        let w = try World(), entry = try w.lend(1_500, to: "Bestie", from: "Cash")
        try w.debts.update(try w.person("Bestie"), name: "Bestie", aliases: ["Juan Dela Cruz"], isSuggested: true)
        let (row, asks) = try ingest(Self.maya("1,000.00"), try processor(w))
        #expect(row.note == "JUAN DELA CRUZ")
        #expect(try asks == w.person("Bestie").id)
        #expect(try row.type == .income && w.balance("Maya") == 11_000 && entry.remainingAmount == 1_500)

        try w.debts.apply(row, to: try w.person("Bestie"))
        #expect(entry.remainingAmount == 500 && row.type == .loanRepayment && row.referenceNumber == "7001234567890")
        #expect(try w.balance("Maya") == 11_000 && w.totals().income == 0)
        // Taking it back keeps the money the bank confirmed.
        try w.debts.delete(try #require(entry.payments.first))
        #expect(try row.type == .income && entry.remainingAmount == 1_500 && w.balance("Maya") == 11_000)
    }

    @Test func moneyBeyondWhatWasOwedStaysIncome() throws {
        let w = try World()
        let newer = try w.lend(300, from: nil, daysAgo: 1), older = try w.lend(500, from: nil, daysAgo: 20)
        let row = try ingest(Self.maya("600.00"), try processor(w)).row
        try w.debts.apply(row, to: try w.person("Juan"))
        #expect(older.isSettled && newer.remainingAmount == 200)
        #expect(try w.totals().income == 0)
        let extra = try ingest(Self.maya("1,000.00", reference: "7001234567899"), try processor(w)).row
        try w.debts.apply(extra, to: try w.person("Juan"))
        #expect(try newer.isSettled && extra.type == .income && w.totals().income == 800 && w.balance("Maya") == 11_600)
        #expect(throws: LedgerError.notEditable) { try w.debts.apply(extra, to: try w.person("Juan")) }
    }

    @Test func onlySomeoneWhoOwesIsSuggested() throws {
        let w = try World()
        try w.lend(100, to: "Juan"); try w.lend(100, to: "Maria Santos")
        func match(_ sender: String) throws -> String? { DebtMatcher.debtor(for: sender, in: try w.people())?.displayName }
        #expect(try match("juan") == "Juan" && match("JUAN DELA CRUZ") == "Juan" && match("Maria Santos") == "Maria Santos")
        #expect(try match("MARIA REYES") == nil && match("JUANITO CRUZ") == nil && match("J**N D.") == nil && match("") == nil)
        try w.lend(100, to: "Juan Dela")
        #expect(try match("JUAN DELA CRUZ") == nil)
        try w.debts.setForgiven(true, try #require(try w.person("Maria Santos").entries.first))
        #expect(try match("Maria Santos") == nil)
        #expect(try ingest(Self.maya("50.00", from: "PEDRO REYES"), try processor(w)).asks == nil)
    }

    @Test func aRepaymentAlreadyRecordedIsNotLoggedTwice() throws {
        let w = try World(), entry = try w.lend(1_000), date = try Date("2026-12-27T06:00:00Z", strategy: .iso8601)
        try w.debts.repay(entry, amount: 1_000, account: try w.f.account("Maya"), date: date)
        guard case .duplicate = try processor(w).ingest(Self.maya("1,000.00")) else { Issue.record("Counted twice"); return }
        #expect(try w.balance("Maya") == 11_000)
        // Someone else sending the same amount is new money.
        #expect(try ingest(Self.maya("1,000.00", from: "PEDRO REYES"), try processor(w)).row.type == .income)
    }
}
