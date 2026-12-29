import Foundation
import SwiftData
import Testing
@testable import Pitaka

private typealias Row = Pitaka.Transaction

@MainActor
@Suite struct AccountLifecycleTests {
    private func service(_ f: Fixture) -> AccountLifecycleService { AccountLifecycleService(context: f.context) }
    private func accounts(_ f: Fixture) throws -> [Account] { try f.context.fetch(FetchDescriptor<Account>()) }
    private func bills(_ f: Fixture) throws -> [RecurringBill] { try f.context.fetch(FetchDescriptor<RecurringBill>()) }
    private func deleted(_ f: Fixture) throws -> [DeletedRecord] { try f.context.fetch(FetchDescriptor<DeletedRecord>()) }
    private func safe(_ f: Fixture) throws -> SafeToSpendSnapshot {
        SafeToSpendCalculator(payday: AppDefaults.payday, buffer: 0).snapshot(accounts: try accounts(f), bills: try bills(f), rate: nil)
    }
    private func runway(_ f: Fixture) throws -> Runway? { Runway(try f.rows(), spendable: try accounts(f).spendableTotal) }
    private var lastMonth: Date { Calendar.current.date(byAdding: .month, value: -1, to: Calendar.current.dateInterval(of: .month, for: .now)!.start)!.addingTimeInterval(3_600) }

    private func addBill(_ f: Fixture, paidFrom account: Account, name: String = "Water") throws -> RecurringBill {
        var draft = BillDraft()
        (draft.name, draft.amount, draft.fundingAccount) = (name, 300, account)
        try f.ledger.save(draft)
        return try #require(try bills(f).first { $0.name == name })
    }

    // MARK: Archiving

    @Test("An archived account leaves safe to spend, runway, net worth and pickers, and keeps its history")
    func archiving() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), maya = try f.account("Maya")
        try f.ledger.save(TransactionDraft(type: .income, amount: 1_000, date: lastMonth, account: cash))
        try f.ledger.save(TransactionDraft(type: .income, amount: 5_000, date: lastMonth, account: maya))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 500, date: lastMonth, account: maya, note: "Rent"))
        let bill = try addBill(f, paidFrom: maya)
        #expect(try safe(f).spendablePool == 5_500 && runway(f)?.months == 11)
        let before = LedgerTotals(try f.rows()), stamp = maya.updatedAt

        try service(f).archive(maya)
        #expect(maya.isArchived && maya.updatedAt > stamp)
        #expect(try safe(f).spendablePool == 1_000)
        #expect(try runway(f)?.months == 2)
        #expect(NetWorth(accounts: try accounts(f), coins: CryptoSummary([]), rate: nil).liquid == 1_000)
        #expect(try !accounts(f).postable.contains(maya) && AccountEntity.postable(in: f.context, matching: "maya").isEmpty)
        #expect(try LedgerTotals(f.rows()) == before && f.rows().count == 3)
        #expect(bill.payableAccount == nil && bill.fundingAccount === maya)

        try service(f).unarchive(maya)
        #expect(try safe(f).spendablePool == 5_500 && runway(f)?.months == 11 && maya.balance == 4_500)
        #expect(bill.payableAccount === maya)
    }

    @Test("Archiving one pocket takes only that pocket out of its card")
    func archivingAPocket() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .eWallet, openingBalance: 100, parent: maya)
        let savings = try f.ledger.addAccount(name: "Savings", kind: .eWallet, openingBalance: 900, parent: maya)
        try service(f).archive(savings)
        #expect(maya.balance == 100 && maya.spendableBalance == 100 && savings.balance == 900)
        #expect(try accounts(f).spendableTotal == 100)
        try service(f).archive(wallet)
        #expect(try maya.balance == 0 && !accounts(f).postable.contains(maya))
    }

    // MARK: Deleting

    @Test("An unused account goes at once and leaves a deletion for the other device")
    func deletingUnused() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), id = maya.id
        #expect(try service(f).links(of: maya).isEmpty)
        try service(f).delete(maya)
        #expect(try accounts(f).map(\.name).sorted() == ["Cash", "GCash", "Landbank"])
        #expect(try deleted(f).map(\.id) == [id])
    }

    @Test("Counts are exact, pockets included")
    func counting() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), cash = try f.account("Cash")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .eWallet, parent: maya), savings = try f.ledger.addAccount(name: "Savings", kind: .eWallet, parent: maya)
        for amount in [1, 2, 3] as [Decimal] { try f.ledger.save(TransactionDraft(type: .expense, amount: amount, account: wallet)) }
        // Both sides are in the family: one row, and not shared.
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 4, account: wallet, destinationAccount: savings))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 5, account: savings, destinationAccount: cash))
        _ = try addBill(f, paidFrom: wallet)
        _ = try addBill(f, paidFrom: savings, name: "Power")
        try DebtLedgerService(context: f.context).save(DebtDraft(personName: "Juan", amount: 50, account: wallet))
        let links = try service(f).links(of: maya)
        #expect(links == AccountLinks(transactions: 6, bills: 2, ious: 1, shared: 2, pockets: 2))
        #expect(links.summary == "Linked to 6 transactions, 2 recurring bills, and 1 IOU")
        #expect(AccountLinks(transactions: 18, bills: 2).summary == "Linked to 18 transactions and 2 recurring bills")
        #expect(AccountLinks(bills: 1).summary == "Linked to 1 recurring bill")
    }

    @Test("Deleting an account but not its history keeps every total, names the account and unlinks its bills")
    func deletingKeepsHistory() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), cash = try f.account("Cash")
        let bill = try addBill(f, paidFrom: maya)
        let occurrence = try #require(bill.unpaidOccurrences(through: .now.addingTimeInterval(40 * 86_400)).first)
        try f.ledger.log(bill, for: occurrence, rate: nil)
        let lunch = try f.ledger.save(TransactionDraft(type: .expense, amount: 100, account: maya, note: "Lunch"))
        let moved = try f.ledger.save(TransactionDraft(type: .transfer, amount: 40, account: maya, destinationAccount: cash, feeAmount: 15))
        let back = try f.ledger.save(TransactionDraft(type: .transfer, amount: 10, account: cash, destinationAccount: maya))
        let totals = LedgerTotals(try f.rows()), money = cash.balance, stamps = try f.rows().map(\.updatedAt)

        try service(f).delete(maya)
        #expect(LedgerTotals(try f.rows()) == totals && cash.balance == money)
        #expect(lunch.account == nil && lunch.accountNameSnapshot == "Maya" && lunch.accountLabel == "Deleted (Maya)" && lunch.title == "Lunch")
        // In Activity it reads as before: signed, and with the name.
        #expect(TransactionRow(transaction: lunch).detail.hasPrefix("Deleted (Maya), ") && TransactionRow(transaction: lunch).change == -100)
        #expect(!TransactionRow(transaction: moved, account: cash).detail.contains("Maya"))
        #expect(moved.title == "Deleted (Maya) to Cash" && back.title == "Cash to Deleted (Maya)")
        #expect(bill.fundingAccount == nil && bill.payableAccount == nil && bill.transactions.count == 1)
        // The payment that was made isn't due again, and the next one waits for an account.
        #expect(!bill.unpaidOccurrences(through: occurrence.dueDate).contains(occurrence))
        #expect(throws: LedgerError.billNeedsAccount(name: "Water")) { try f.ledger.log(bill, for: occurrence, rate: nil) }
        // Letting go of the account is no edit of the entries.
        #expect(try f.rows().map(\.updatedAt) == stamps)
        #expect(ActivityEntry(lunch).contains(try #require(SearchWord("maya", locale: .current))))
        #expect(try safe(f).spendablePool == money)
    }

    @Test("An entry of a deleted account can still be corrected, or moved to another account")
    func editingAfterwards() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), cash = try f.account("Cash")
        let lunch = try f.ledger.save(TransactionDraft(type: .expense, amount: 100, account: maya, categoryID: "food"))
        let moved = try f.ledger.save(TransactionDraft(type: .transfer, amount: 40, account: maya, destinationAccount: cash))
        try service(f).delete(maya)

        let editor = EntryEditorModel(row: lunch, ledger: f.ledger)
        editor.fields.amount = "120"
        #expect(editor.canSave && editor.save(with: f.ledger))
        #expect(lunch.amount == 120 && lunch.accountLabel == "Deleted (Maya)")
        let transfer = EntryEditorModel(row: moved, ledger: f.ledger)
        transfer.fields.amount = "50"
        #expect(transfer.canSave && transfer.save(with: f.ledger) && cash.balance == 50)
        // Another type needs an account again.
        transfer.select(.expense)
        #expect(!transfer.canSave)

        let mover = EntryEditorModel(row: lunch, ledger: f.ledger)
        mover.fields.account = cash
        #expect(mover.save(with: f.ledger) && lunch.accountNameSnapshot == nil && lunch.accountLabel == "Cash" && cash.balance == -70)
        #expect(throws: LedgerError.accountRequired) { try f.ledger.save(TransactionDraft(type: .expense, amount: 1)) }
    }

    @Test("Deleting its transactions too leaves other balances, coins and IOUs as they were")
    func deletingHistory() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), cash = try f.account("Cash"), btc = try f.asset("bitcoin")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .eWallet, parent: maya), savings = try f.ledger.addAccount(name: "Savings", kind: .eWallet, parent: maya)
        let bill = try addBill(f, paidFrom: wallet), debts = DebtLedgerService(context: f.context)
        let occurrence = try #require(bill.unpaidOccurrences(through: .now.addingTimeInterval(40 * 86_400)).first)
        try f.ledger.log(bill, for: occurrence, rate: nil)
        try f.ledger.save(TransactionDraft(type: .expense, amount: 100, account: wallet))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 30, account: wallet, destinationAccount: savings))
        let shoes = CoolOffItem(title: "Shoes", estimatedPricePHP: 900)
        f.context.insert(shoes)
        try f.ledger.save(TransactionDraft(type: .expense, amount: 900, account: wallet, coolOffItemID: shoes.id))
        let kept = try f.ledger.save(TransactionDraft(type: .transfer, amount: 40, account: wallet, destinationAccount: cash))
        _ = try f.buy(btc, php: "6400", qty: "2", from: wallet)
        let loan = try debts.save(DebtDraft(personName: "Juan", amount: 500, account: wallet))
        let payment = try debts.repay(loan, amount: 200, account: savings)
        #expect(shoes.status == .bought)

        try service(f).delete(maya, history: .remove)
        #expect(try accounts(f).map(\.name).sorted() == ["Cash", "GCash", "Landbank"])
        #expect(try Set(f.rows().map(\.type)) == [.transfer, .cryptoBuy, .loanGiven, .loanRepayment] && f.rows().count == 4)
        #expect(cash.balance == 40 && kept.title == "Deleted (Wallet) to Cash")
        #expect(btc.quantity == 2 && loan.remainingAmount == 300 && loan.fundingAccountID == nil && payment.receivedAccountID == nil)
        #expect(shoes.status != .bought && shoes.linkedTransactionID == nil)
        #expect(bill.fundingAccount == nil && bill.transactions.isEmpty)
        // It was paid, so it isn't due again.
        #expect(!bill.unpaidOccurrences(through: occurrence.dueDate).contains(occurrence))
        // Every deletion is noted: 3 accounts, the bill payment, 2 expenses and a transfer.
        #expect(try deleted(f).count == 7)
        // An IOU whose account is gone can still be corrected, and keeps its row.
        try debts.save(DebtDraft(personName: "Juan", amount: 600), editing: loan)
        #expect(try loan.remainingAmount == 400 && f.rows().first { $0.type == .loanGiven }?.amount == 600)
    }

    @Test("The last account can go, and nothing divides by zero")
    func deletingTheLastAccount() throws {
        let f = try Fixture()
        try f.ledger.save(TransactionDraft(type: .income, amount: 1_000, date: lastMonth, account: try f.account("Cash")))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 500, date: lastMonth, account: try f.account("Cash")))
        let bill = try addBill(f, paidFrom: try f.account("Maya"))
        for account in try accounts(f) { try service(f).delete(account) }
        #expect(try accounts(f).isEmpty)
        let snapshot = try safe(f)
        #expect(snapshot.spendablePool == 0 && snapshot.exactPace <= 0)
        #expect(snapshot.simulatePurchase(100).spendablePool == -100)
        #expect(try runway(f)?.months == 0)
        #expect(Runway([], spendable: 0) == nil)
        #expect(NetWorth(accounts: [], coins: CryptoSummary([]), rate: nil).total() == 0)
        #expect(AccountSuggestion.account(for: .expense, categoryID: nil, history: try f.rows(), accounts: []) == nil)
        for mode in QuickLogModel.Mode.available {
            let model = QuickLogModel(mode: mode)
            model.prepare(accounts: [], history: try f.rows(), assets: [], fx: nil)
            #expect(model.account == nil && model.destination == nil && model.missing != nil)
        }
        f.ledger.logAutomaticBills(rate: nil)
        #expect(bill.payableAccount == nil)

        // The starter accounts don't come back, and the empty ledger can be backed up and restored.
        try SeedData.installIfNeeded(in: f.context)
        #expect(try accounts(f).isEmpty)
        let backup = try LedgerBackup.read(LedgerBackup(of: f.context).encoded())
        try backup.restore(into: f.context)
        #expect(try accounts(f).isEmpty && f.rows().count == 2)
        var old = backup
        old.version = 4
        #expect(throws: BackupError.damaged("it has no accounts")) { try old.validate() }
        let new = try f.ledger.save(AccountDraft(name: "MariBank", logoName: "logo-maribank", openingBalance: 250))
        #expect(try safe(f).spendablePool == 250 && new.kind == .bank)
    }

    @Test("The editor fills in a new account from its logo, and never changes a balance")
    func editor() throws {
        let f = try Fixture(), gotyme = try #require(AppDefaults.accountLogos.first { $0.name == "GoTyme" }), maribank = try #require(AppDefaults.accountLogos.first { $0.name == "MariBank" })
        let new = AccountEditorModel()
        #expect(!new.canSave)
        new.select(maribank)
        new.select(gotyme)
        #expect(new.draft.name == "GoTyme" && new.draft.kind == .bank && new.canSave)
        new.draft.name = "My GoTyme"
        new.select(maribank)
        #expect(new.draft.name == "My GoTyme" && new.draft.logoName == "logo-maribank")
        new.openingText = "1,250.50"
        #expect(new.save(with: f.ledger))
        let saved = try f.account("My GoTyme")
        #expect(saved.balance == d("1250.50") && saved.sortOrder == 4)

        let edit = AccountEditorModel(saved)
        #expect(!edit.canSave)
        edit.draft.name = "Savings"
        #expect(edit.save(with: f.ledger) && saved.name == "Savings" && saved.balance == d("1250.50"))
        try service(f).delete(saved)
        #expect(edit.existing == nil && !edit.save(with: f.ledger))
        #expect(throws: LedgerError.changedMeanwhile) { try service(f).delete(saved) }
    }
}

/// Deletions between two devices that share a ledger.
@MainActor
@Suite struct AccountDeletionSyncTests {
    private func pair() async throws -> (phone: SyncDevice, mac: SyncDevice) {
        let phone = try SyncDevice(), mac = try SyncDevice(seeded: true)
        try phone.addAccounts()
        try await sync(phone, mac)
        return (phone, mac)
    }
    private func sync(_ first: SyncDevice, _ second: SyncDevice) async throws {
        for (from, to) in [(first, second), (second, first)] {
            let packed = try await from.engine.makeEnvelope(lastKnownPeerSyncAt: nil).compressed()
            _ = try await to.engine.merge(SyncEnvelope(compressed: packed), choice: nil)
        }
        #expect(try first.ledgerNow() == second.ledgerNow())
    }
    private func service(_ device: SyncDevice) -> AccountLifecycleService { AccountLifecycleService(context: device.context) }
    private func names(_ device: SyncDevice) throws -> [String] { try device.all(Account.self).map(\.name).sorted() }

    @Test("A deleted account stays deleted on both devices, whoever syncs first", arguments: [true, false], [AccountLifecycleService.History.keep, .remove])
    func staysDeleted(phoneFirst: Bool, history: AccountLifecycleService.History) async throws {
        let (phone, mac) = try await pair()
        try phone.spend(150, from: "Maya", note: "Lunch")
        var draft = BillDraft()
        (draft.name, draft.amount, draft.fundingAccount) = ("Water", 300, try phone.account("Maya"))
        try phone.ledger.save(draft)
        try await sync(phone, mac)

        try service(phone).delete(try phone.account("Maya"), history: history)
        for _ in 1...3 {
            if phoneFirst { try await sync(phone, mac) } else { try await sync(mac, phone) }
            for device in [phone, mac] {
                #expect(try names(device) == ["Cash", "Landbank"])
                #expect(try device.all(Row.self).map(\.accountLabel) == (history == .keep ? ["Deleted (Maya)"] : []))
                #expect(try device.all(RecurringBill.self).map { $0.fundingAccount?.name } == [nil])
            }
        }
    }

    @Test("What the other device logged, edited or chose there meanwhile is kept, without bringing the account back")
    func usedMeanwhile() async throws {
        let (phone, mac) = try await pair()
        try phone.spend(100, from: "Maya")
        try phone.spend(200, from: "Maya")
        try await sync(phone, mac)

        // Corrected on the Mac before the phone deletes the account, so the older change must survive the newer deletion.
        try mac.edit(try mac.row(100), to: 110)
        try service(phone).delete(try phone.account("Maya"))
        try mac.spend(5, from: "Maya")
        try mac.ledger.save(TransactionDraft(type: .transfer, amount: 60, account: mac.account("Maya"), destinationAccount: mac.account("Cash")))
        var draft = BillDraft()
        (draft.name, draft.amount, draft.fundingAccount) = ("Power", 900, try mac.account("Maya"))
        try mac.ledger.save(draft)
        try mac.ledger.addAccount(name: "New", kind: .cash)
        try mac.ledger.setCardOrder(try mac.all(Account.self).sorted { $0.name > $1.name }.map(\.id))

        try await sync(mac, phone)
        try await sync(phone, mac)
        for device in [phone, mac] {
            #expect(try names(device) == ["Cash", "Landbank", "New"])
            #expect(try device.amounts() == [5, 60, 110, 200])
            #expect(try device.all(Row.self).allSatisfy { $0.accountLabel == "Deleted (Maya)" })
            #expect(try device.balance("Cash") == 10_060)
            #expect(try device.all(RecurringBill.self).allSatisfy { $0.fundingAccount == nil })
        }
    }

    @Test("A pocket added while its institution was deleted elsewhere becomes an account of its own")
    func orphanedPocket() async throws {
        let (phone, mac) = try await pair()
        let bank = try phone.ledger.addAccount(name: "Bank", kind: .bank)
        try phone.ledger.addAccount(name: "Everyday", kind: .bank, parent: bank)
        try await sync(phone, mac)
        try service(phone).delete(bank)
        try mac.ledger.addAccount(name: "Trip", kind: .bank, openingBalance: 70, parent: mac.account("Bank"))
        try await sync(phone, mac)
        for device in [phone, mac] {
            #expect(try names(device) == ["Cash", "Landbank", "Maya", "Trip"])
            #expect(try !device.account("Trip").isPocket && device.balance("Trip") == 70)
        }
    }

    @Test("Archiving travels, and the last account can be deleted on both devices")
    func archivedAndEmpty() async throws {
        let (phone, mac) = try await pair()
        try phone.spend(10, from: "Cash")
        try service(phone).archive(try phone.account("Cash"))
        try await sync(phone, mac)
        #expect(try mac.account("Cash").isArchived && mac.balance("Cash") == 9_990)
        try service(mac).unarchive(try mac.account("Cash"))
        for account in try mac.all(Account.self) { try service(mac).delete(account) }
        try await sync(mac, phone)
        for device in [phone, mac] { #expect(try names(device).isEmpty && device.amounts() == [10]) }
    }

    @Test("A refused save changes nothing")
    func rollsBack() async throws {
        struct Stop: Error {}
        let device = try SyncDevice()
        try device.addAccounts()
        let row = try device.spend(10, from: "Maya"), maya = try device.account("Maya")
        #expect(throws: Stop.self) {
            try device.context.inOneSave {
                row.account = nil
                device.context.delete(maya)
                throw Stop()
            }
        }
        #expect(try device.balance("Maya") == 9_990 && names(device) == ["Cash", "Landbank", "Maya"])
        #expect(try device.all(DeletedRecord.self).isEmpty)
    }
}
