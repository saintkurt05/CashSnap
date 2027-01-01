import CoreTransferable
import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct ExportTests {
    // MARK: Fixtures

    private static let marker = "ZZMARK"

    /// Every field of every model filled in, with marker text wherever someone can type.
    private func richLedger() throws -> (container: ModelContainer, context: ModelContext) {
        let container = try AppStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let ledger = LedgerService(context: context), m = Self.marker
        let cash = try ledger.addAccount(name: "\(m) cash", kind: .cash, openingBalance: d("0.1"))
        let bank = try ledger.addAccount(name: "\(m) bank", kind: .bank)
        bank.logoName = "\(m)-logo"; bank.cardStyle = .forest
        let wallet = try ledger.addAccount(name: "\(m) wallet", kind: .eWallet, parent: bank)
        let savings = try ledger.addAccount(name: "\(m) savings", kind: .eWallet, isSpendable: false, parent: bank)
        let old = try ledger.addAccount(name: "\(m) old", kind: .bank)
        try AccountLifecycleService(context: context).archive(old)

        try ledger.save(BillDraft(name: "\(m) stream", category: .subscription, amount: d("199.99"), cycle: .monthly, dueDay: 31, startDate: .now.addingTimeInterval(-90 * 86_400),
                                  fundingAccount: wallet, autoLogExpense: true, notes: "\(m) plan", logoAssetName: "\(m)-asset", logoImageData: Data([0, 1, 254, 255]), symbolName: "tv"))
        try ledger.save(BillDraft(name: "\(m) rent", category: .rent, amount: 1200, cycle: .yearly, dueDay: 5, isActive: false))
        try ledger.save(BillDraft(name: "\(m) weekly", category: .utilities, amount: d("33.33"), cycle: .weekly, fundingAccount: cash))
        let stream = try #require(try context.fetch(FetchDescriptor<RecurringBill>()).first { $0.name.hasSuffix("stream") })
        for occurrence in stream.unpaidOccurrences(through: .now) { try ledger.log(stream, for: occurrence, rate: nil, date: occurrence.dueDate) }

        try ledger.save(TransactionDraft(type: .income, amount: 5000, account: wallet, categoryID: AppDefaults.categories.first { $0.kind == .income }?.id, note: "\(m) pay", tags: ["\(m)tag", "b"], referenceNumber: "\(m)ref"))
        try ledger.save(TransactionDraft(type: .expense, amount: d("12.34"), account: cash, categoryID: AppDefaults.categories.first?.id, note: "\(m) lunch, \"quoted\"\n=1+1"))
        try ledger.save(TransactionDraft(type: .expense, amount: 7, account: cash, categoryID: "\(m)-unknown-category"))
        try ledger.save(TransactionDraft(type: .transfer, amount: 300, account: wallet, destinationAccount: savings, feeAmount: 15))
        try ledger.save(TransactionDraft(type: .fee, amount: 5, account: savings))
        try ledger.reconcile(savings, actualBalance: d("290.123456789"), note: "\(m) check")
        let debts = DebtLedgerService(context: context)
        let loan = try debts.save(DebtDraft(personName: "\(m) Juan", contactIdentifier: "\(m)-contact", amount: d("1500.5"), reason: "\(m) split", dueDate: .now, account: cash, notes: "\(m) note"))
        try debts.repay(loan, amount: 500, account: wallet, note: "\(m) part")
        try debts.update(try #require(loan.person), name: "\(m) Juan", aliases: ["\(m) DELA CRUZ", "B"], isSuggested: false)
        try debts.setForgiven(true, try debts.save(DebtDraft(direction: .iOwe, personName: "\(m) Mia", amount: 80)))
        try debts.split(TransactionDraft(type: .expense, amount: 90, account: cash, note: "\(m) dinner"), shares: [DebtShare(name: "\(m) Paolo", amount: 30)])
        let bought = CoolOffItem(title: "\(m) shoes", estimatedPricePHP: d("4995.123456789012345678"), sourceNote: "\(m) mall", duration: .days7), skipped = CoolOffItem(title: "\(m) lamp", estimatedPricePHP: 9)
        context.insert(bought); context.insert(skipped)
        skipped.skip()
        try ledger.save(TransactionDraft(type: .expense, amount: 11, account: cash, note: "\(m) shoes", coolOffItemID: bought.id))
        try SavingsGoalService(context: context).setAside(d("0.123456789012345678"), for: SavingsGoalService(context: context).create(name: "\(m) trip", target: d("9000.5")))
        let gone = try ledger.addAccount(name: "\(m) gone", kind: .bank), goneToo = try ledger.addAccount(name: "\(m) gone too", kind: .bank)
        try ledger.save(TransactionDraft(type: .transfer, amount: 4, account: gone, destinationAccount: goneToo))
        for account in [gone, goneToo] { try AccountLifecycleService(context: context).delete(account) }
        let one = try ledger.watch(coinID: "\(m)-one", symbol: "\(m)1", name: "\(m) One", assetClass: .stablecoin)
        let two = try ledger.watch(coinID: "\(m)-two", symbol: "\(m)2", name: "\(m) Two")
        try ledger.save(TransactionDraft(type: .cryptoBuy, amount: 640, account: wallet, asset: one, assetQuantity: d("10.123456789012345678"), feeAmount: d("0.1"), feeCurrency: .token, fxRateUsed: d("64.5"), marketFXRate: 63))
        try ledger.convert(ConversionDraft(from: one, fromQuantity: 3, to: two, toQuantity: d("0.000000000000000001"), valueUSD: 3, fxRate: 64, note: "\(m) swap"))
        two.currentPriceUSD = d("98765432.123456789012345678"); two.change24hPercent = d("-1.5"); two.priceUpdatedAt = Date(timeIntervalSinceReferenceDate: 812_345_678.123_456_7); two.isSamplePrice = true
        context.insert(FXRateSnapshot(rate: d("61.123456789012345678"), source: "\(m) source", publishedAt: .now.addingTimeInterval(-86_400), fetchedAt: .now))
        try context.save()
        return (container, context)
    }

    private func contents(of context: ModelContext) throws -> LedgerBackup { try LedgerBackup(of: context, now: Date(timeIntervalSinceReferenceDate: 0)) }
    private func richBackup() throws -> LedgerBackup {
        let (container, context) = try richLedger()
        return try withExtendedLifetime(container) { try contents(of: context) }
    }
    private func balances(in context: ModelContext) throws -> [String: Decimal] {
        Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Account>()).map { ($0.id.uuidString, $0.balance) })
    }
    private func emptyLedger() throws -> (container: ModelContainer, context: ModelContext) {
        let container = try AppStore.makeContainer(inMemory: true)
        return (container, container.mainContext)
    }
    private func day(_ text: String) throws -> Date { try Date("\(text)T12:00:00Z", strategy: .iso8601) }

    // MARK: Summary

    @Test func summaryNeverContainsAnythingPersonal() throws {
        let (container, context) = try richLedger()
        let rows = try context.fetch(FetchDescriptor<Pitaka.Transaction>()), bills = try context.fetch(FetchDescriptor<RecurringBill>())
        for period in SnapshotExport.Period.allCases {
            for format in SnapshotExport.FileFormat.allCases {
                let export = SnapshotExport(transactions: rows, bills: bills, rate: nil, period: period, format: format)
                let shared = export.text + export.fileName
                #expect(!shared.localizedCaseInsensitiveContains(Self.marker), "\(period) \(format) leaks typed text")
                for id in rows.map(\.id) + bills.map(\.id) { #expect(!shared.localizedCaseInsensitiveContains(id.uuidString)) }
                #expect(shared.firstMatch(of: /\d{4}-\d{2}-\d{2}/) == nil, "\(period) \(format) has an exact date")
                #expect(!shared.contains("290.12"), "\(period) \(format) has a balance")
            }
        }
        #expect(!SnapshotExport(transactions: rows, bills: bills, rate: nil, period: .thisMonth).isEmpty)
        _ = container
    }

    @Test func summaryAddsUpByMonth() throws {
        let (container, context) = try emptyLedger()
        let ledger = LedgerService(context: context)
        let account = try ledger.addAccount(name: "A", kind: .cash)
        let food = try #require(AppDefaults.categories.first { $0.kind == .expense })
        let rent = RecurringBill(name: "Home", category: .rent, amount: 1200, billingCycle: .yearly, dueDay: 1)
        let dollars = RecurringBill(name: "App", category: .subscription, amount: 20, currencyCode: "USD-ish", dueDay: 1)
        context.insert(rent); context.insert(dollars)
        try ledger.save(TransactionDraft(type: .expense, amount: 100, date: try day("2026-10-10"), account: account, categoryID: food.id))
        try ledger.save(TransactionDraft(type: .income, amount: d("1234.5"), date: try day("2026-12-02"), account: account))
        try ledger.save(TransactionDraft(type: .expense, amount: d("0.1"), date: try day("2026-12-03"), account: account, categoryID: food.id, feeAmount: 2))
        try ledger.save(TransactionDraft(type: .expense, amount: d("0.2"), date: try day("2026-12-04"), account: account, categoryID: food.id))
        try ledger.save(TransactionDraft(type: .expense, amount: 5, date: try day("2026-12-04"), account: account))
        try ledger.save(TransactionDraft(type: .recurringBill, amount: 1200, date: try day("2026-12-05"), account: account, bill: rent, billPeriodKey: "2026"))
        let rows = try context.fetch(FetchDescriptor<Pitaka.Transaction>()), utc = try #require(TimeZone(identifier: "UTC"))
        func export(_ period: SnapshotExport.Period, rate: Decimal? = nil) throws -> SnapshotExport {
            SnapshotExport(transactions: rows, bills: [rent, dollars], rate: rate, period: period, now: try day("2026-12-20"), timeZone: utc)
        }
        let year = try export(.lastYear)
        #expect(year.months.map(\.month) == ["2026-10", "2026-11", "2026-12"])
        #expect(year.months.map(\.isUnfinished) == [false, false, true])
        #expect(year.fileName == "cashsnap-summary-2026-10-to-2026-12.json")
        let december = try #require(year.months.last)
        #expect(december.income == "1234.50" && december.spent == "1207.30" && december.fees == "2.00" && december.net == "27.20")
        #expect(december.savingsRatePercent == "2.20")
        #expect(december.spendingByCategory == [.init(name: "Uncategorized", amount: "5.00"), .init(name: food.name, amount: "0.30")])
        #expect(december.billPaymentsByCategory == [.init(name: BillCategory.rent.title, amount: "1200.00")])
        #expect(year.months.first?.savingsRatePercent == nil && year.months.first?.net == "-100.00")
        #expect(year.fixedCostsPerMonth == .init(subscriptions: "0.00", essentials: "100.00", total: "100.00", dollarBillsLeftOut: 1))
        #expect(try export(.lastYear, rate: 60).fixedCostsPerMonth.subscriptions == "1200.00")
        #expect(try export(.lastMonth).isEmpty)
        #expect(try export(.thisMonth).fileName == "cashsnap-summary-2026-12.json")
        _ = container
    }

    @Test func amountsLookTheSameEverywhere() {
        #expect(SnapshotExport.text(d("1234567.5")) == "1234567.50")
        #expect(SnapshotExport.text(d("-0.001")) == "0.00")
        #expect(SnapshotExport.text(d("-12.3")) == "-12.30")
        #expect(SnapshotExport.text(d("12345678901234567890.12")) == "12345678901234567890.12")
    }

    @Test func csvCellsAreQuotedAndDisarmed() {
        let cases = [("Food", "Food"), ("Food, drink", "\"Food, drink\""), ("The \"good\" one", "\"The \"\"good\"\" one\""), ("a\r\nb", "\"a\r\nb\""),
                     ("=1+1", "'=1+1"), ("+63", "'+63"), ("-x", "'-x"), ("@SUM(A1)", "'@SUM(A1)"), (" =1", "' =1"), ("\t=1", "'\t=1"),
                     ("=A1,B1", "\"'=A1,B1\""), ("-45.00", "-45.00"), ("12.30", "12.30"), ("", "")]
        for (text, cell) in cases { #expect(SnapshotExport.csvCell(text) == cell) }
    }

    @Test func sharesUnderTheRightNameAndType() async throws {
        let (container, context) = try richLedger()
        let rows = try context.fetch(FetchDescriptor<Pitaka.Transaction>())
        for format in SnapshotExport.FileFormat.allCases {
            let export = SnapshotExport(transactions: rows, bills: [], rate: nil, period: .thisMonth, format: format)
            let provider = NSItemProvider()
            provider.register(export)
            #expect(provider.registeredTypeIdentifiers.first == format.contentType.identifier)
            #expect(!provider.registeredTypeIdentifiers.contains((format == .json ? SnapshotExport.FileFormat.csv : .json).contentType.identifier))
            #expect(provider.suggestedName == export.fileName)
            let data = await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(forTypeIdentifier: format.contentType.identifier) { data, _ in done.resume(returning: data) }
            }
            #expect(data.map { String(decoding: $0, as: UTF8.self) } == export.text)
        }
        _ = container
    }

    // MARK: Backup

    @Test func roundTripIntoTheSameAndAnEmptyLedger() throws {
        let (container, context) = try richLedger()
        let before = try contents(of: context), money = try balances(in: context)
        let file = try LedgerBackup.read(before.encoded())
        #expect(file == before)
        #expect(before.bills.contains { $0.lastLoggedPeriodKey != nil } && before.transactions.contains { $0.linkID != nil })

        // Drift away from the backup, then return to it.
        let ledger = LedgerService(context: context)
        for row in try context.fetch(FetchDescriptor<Pitaka.Transaction>()).prefix(4) where row.linkID == nil && !row.type.isCrypto { try ledger.delete(row) }
        let extra = try ledger.addAccount(name: "Extra", kind: .cash)
        try ledger.save(TransactionDraft(type: .income, amount: 9, account: extra))
        for bill in try context.fetch(FetchDescriptor<RecurringBill>()).prefix(1) { try ledger.delete(bill) }
        #expect(try contents(of: context) != before)
        try file.restore(into: context)
        #expect(try contents(of: context) == before)
        #expect(try balances(in: context) == money)

        let (emptyContainer, empty) = try emptyLedger()
        try file.restore(into: empty)
        #expect(try contents(of: empty) == before)
        #expect(try balances(in: empty) == money)
        try file.restore(into: empty)
        #expect(try contents(of: empty) == before)
        // A file from before IOUs existed still opens, and leaves none behind.
        var old = before
        old.version = 1; old.debtPeople = nil; old.debts = nil; old.debtPayments = nil; old.coolOffs = nil; old.savingsGoals = nil
        for index in old.transactions.indices { old.transactions[index].debtEntryID = nil; old.transactions[index].debtPortion = nil; old.transactions[index].coolOffItemID = nil }
        try LedgerBackup.read(old.encoded()).restore(into: empty)
        #expect(try empty.fetchCount(FetchDescriptor<DebtEntry>()) == 0 && balances(in: empty) == money)
        _ = (container, emptyContainer)
    }

    @Test func replacesAnUnrelatedLedgerThatSharesCoins() throws {
        let (container, context) = try richLedger()
        let before = try contents(of: context)
        let (otherContainer, other) = try emptyLedger()
        try SeedData.installIfNeeded(in: other)
        try SampleData.install(in: other)
        // The same coin under another id, as on another phone.
        try LedgerService(context: other).watch(coinID: "\(Self.marker)-one", symbol: "x", name: "x")
        try before.restore(into: other)
        #expect(try contents(of: other) == before)
        #expect(try balances(in: other) == balances(in: context))
        // Still a working ledger: deny rules and links are intact.
        try SeedData.eraseEverything(in: other)
        #expect(try other.fetchCount(FetchDescriptor<Pitaka.Transaction>()) == 0)
        #expect(try other.fetchCount(FetchDescriptor<DebtPerson>()) + other.fetchCount(FetchDescriptor<DebtEntry>()) + other.fetchCount(FetchDescriptor<DebtPayment>()) + other.fetchCount(FetchDescriptor<CoolOffItem>()) == 0)
        _ = (container, otherContainer)
    }

    @Test func survivesReopeningTheStore() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        let source = try richLedger()
        let before = try contents(of: source.context)
        do {
            let target = try AppStore.makeContainer(url: url)
            try SeedData.installIfNeeded(in: target.mainContext)
            try SampleData.install(in: target.mainContext)
            try before.restore(into: target.mainContext)
        }
        let reopened = try AppStore.makeContainer(url: url)
        #expect(try contents(of: reopened.mainContext) == before)
        #expect(try balances(in: reopened.mainContext) == balances(in: source.context))
    }

    @Test func aFailureHalfwayChangesNothing() throws {
        struct Stop: Error {}
        let backup = try richBackup()
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        let container = try AppStore.makeContainer(url: url), context = container.mainContext
        try SeedData.installIfNeeded(in: context)
        try SampleData.install(in: context)
        let before = try contents(of: context), money = try balances(in: context)

        #expect(throws: BackupError.notSaved) { try backup.restore(into: context) { throw Stop() } }
        #expect(!context.hasChanges)
        #expect(try contents(of: context) == before)
        #expect(try balances(in: context) == money)
        // What is on disk, seen by someone else.
        #expect(try contents(of: ModelContext(container)) == before)
        // And the ledger still works.
        let account = try #require(try context.fetch(FetchDescriptor<Account>()).first { !$0.isContainer })
        let balance = account.balance
        try LedgerService(context: context).save(TransactionDraft(type: .income, amount: 1, account: account))
        #expect(account.balance == balance + 1)
        try backup.restore(into: context)
        #expect(try contents(of: context) == backup)
    }

    @Test func aRefusedSaveChangesNothing() throws {
        let backup = try richBackup()
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        let before: LedgerBackup
        do {
            let container = try AppStore.makeContainer(url: url)
            try SeedData.installIfNeeded(in: container.mainContext)
            try SampleData.install(in: container.mainContext)
            before = try contents(of: container.mainContext)
        }
        // A read-only store fails in the save itself.
        let schema = Schema(versionedSchema: PitakaSchemaV1.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, allowsSave: false))
        #expect(throws: BackupError.notSaved) { try backup.restore(into: container.mainContext) }
        #expect(try contents(of: container.mainContext) == before)
    }

    @Test func refusesFilesThatDontMakeSense() throws {
        let good = try richBackup()
        #expect(throws: BackupError.notABackup) { try LedgerBackup.read(Data("{\"months\":[]}".utf8)) }
        #expect(throws: BackupError.notABackup) { try LedgerBackup.read(Data("not json".utf8)) }
        var newer = good; newer.version = LedgerBackup.currentVersion + 1
        #expect(throws: BackupError.newerVersion) { try LedgerBackup.read(newer.encoded()) }
        var foreign = good; foreign.baseCurrencyCode = "XXX"
        #expect(throws: BackupError.otherCurrency("XXX")) { try LedgerBackup.read(foreign.encoded()) }

        let pocket = try #require(good.accounts.firstIndex { $0.parentID != nil })
        let parent = try #require(good.accounts.firstIndex { $0.id == good.accounts[pocket].parentID })
        let changes: [(inout LedgerBackup) -> Void] = [
            { $0.accounts = [] },
            { $0.accounts.append($0.accounts[0]) }, { $0.bills.append($0.bills[0]) }, { $0.transactions.append($0.transactions[0]) }, { $0.rates.append($0.rates[0]) },
            { $0.coins[1].coinID = $0.coins[0].coinID },
            { $0.accounts[pocket].parentID = UUID() }, { $0.accounts[parent].parentID = $0.accounts[pocket].id }, { $0.accounts[0].parentID = $0.accounts[0].id },
            { $0.bills[0].fundingAccountID = UUID() },
            { $0.transactions[0].accountID = UUID() }, { $0.transactions[0].destinationAccountID = UUID() },
            { $0.transactions[0].billID = UUID() }, { $0.transactions[0].coinRecordID = UUID() },
            { $0.accounts[0].kind = "vault" }, { $0.accounts[0].cardStyle = "neon" }, { $0.bills[0].category = "x" }, { $0.bills[0].billingCycle = "x" },
            { $0.coins[0].assetClass = "x" }, { $0.transactions[0].type = "x" }, { $0.transactions[0].feeCurrency = "x" },
            { $0.bills[0].dueDay = 32 }, { $0.transactions[0].amount = "12abc" }, { $0.transactions[0].feeAmount = "" }, { $0.coins[0].quantity = "NaN" },
            { $0.debts?[0].personID = UUID() }, { $0.debts?[0].direction = "x" }, { $0.debts?[0].principal = "x" }, { $0.debtPayments?[0].debtID = nil },
            { let debts = $0.debts ?? []; $0.debts = debts + debts }, { $0.coolOffs?[0].status = "x" }, { $0.coolOffs?[0].estimatedPrice = "x" }, { $0.savingsGoals?[0].target = "x" }, { $0.savingsGoals?[0].setAside = "-1" },
            { let goals = $0.savingsGoals ?? []; $0.savingsGoals = goals + goals }, { $0.transactions[0].debtEntryID = UUID() },
            { $0.transactions[0].date = Date(timeIntervalSinceReferenceDate: 1e300) },
        ]
        let target = try emptyLedger()
        try SeedData.installIfNeeded(in: target.context)
        let untouched = try contents(of: target.context)
        for (index, change) in changes.enumerated() {
            var bad = good
            change(&bad)
            #expect(throws: BackupError.self, "Change \(index) was accepted") { try LedgerBackup.read(bad.encoded()) }
            #expect(throws: BackupError.self) { try bad.restore(into: target.context) }
        }
        #expect(try contents(of: target.context) == untouched)
        _ = target.container
    }
}
