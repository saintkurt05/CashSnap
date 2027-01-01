import Foundation
import SwiftData

enum BackupError: LocalizedError, Equatable {
    case notABackup
    case newerVersion
    case otherCurrency(String)
    /// Says what is wrong, to finish the sentence "This backup can’t be used: …".
    case damaged(String)
    case notSaved

    var errorDescription: String? {
        switch self {
        case .notABackup: "That file isn’t a CashSnap backup. Choose a file made with Back up."
        case .newerVersion: "This backup comes from a newer version of CashSnap. Update the app, then try again."
        case let .otherCurrency(code):
            "This backup is in \(code), but CashSnap is set to \(AppDefaults.baseCurrencyCode). Restoring would mislabel every amount, so nothing was changed."
        case let .damaged(reason): "This backup can’t be used: \(reason). Nothing was changed. Try another backup."
        case .notSaved: "The backup couldn’t be restored, so nothing was changed. Free up storage if it’s low, then try again."
        }
    }
}

/// Everything in the ledger, as one unencrypted JSON file. Settings such as appearance aren't part of it.
///
/// Decimals are the stored text, and dates are seconds since 2001, so both come back exactly.
/// A new stored property on a model needs a line in its record, in `init(of:)` and in `restore`.
/// Make it optional here and raise `currentVersion`, so older files still open.
struct LedgerBackup: Codable, Equatable, Sendable {
    static let formatName = "pitaka-backup"
    /// 2 added IOUs. 3 added when each record last changed. 4 added paused purchases. 5 added the names of deleted
    /// accounts, and allows a ledger without any. 6 added savings goals.
    static let currentVersion = 6

    var format = formatName
    var version = currentVersion
    var createdAt: Date
    var baseCurrencyCode: String
    var accounts: [AccountRecord]
    var bills: [BillRecord]
    var coins: [CoinRecord]
    var transactions: [TransactionRecord]
    var rates: [RateRecord]
    var debtPeople: [DebtPersonRecord]?
    var debts: [DebtRecord]?
    var debtPayments: [DebtPaymentRecord]?
    var coolOffs: [CoolOffRecord]?
    var savingsGoals: [SavingsGoalRecord]?

    struct AccountRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var parentID: UUID?
        var name: String
        var kind: String
        var logoName: String?
        var cardStyle: String?
        var isSpendable: Bool
        var openingBalance: ExactDecimalString
        var sortOrder: Int
        var isArchived: Bool
        var createdAt: Date
        var updatedAt: Date?
        var changedBy: String?
    }

    struct BillRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var fundingAccountID: UUID?
        var name: String
        var category: String
        var amount: ExactDecimalString
        var currencyCode: String
        var billingCycle: String
        var dueDay: Int
        var startDate: Date
        var autoLogExpense: Bool
        var isActive: Bool
        var notes: String?
        var lastLoggedPeriodKey: String?
        var sortOrder: Int
        var createdAt: Date
        var logoAssetName: String?
        var fallbackSymbolName: String
        var logoImageData: Data?
        var updatedAt: Date?
        var changedBy: String?
        var periodUpdatedAt: Date?
    }

    struct CoinRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var coinID: String
        var symbol: String
        var name: String
        var assetClass: String
        var isWatchlistOnly: Bool
        var sortOrder: Int
        var createdAt: Date
        var priceUpdatedAt: Date?
        var isSamplePrice: Bool
        var quantity: ExactDecimalString
        var averageBuyPriceUSD: ExactDecimalString
        var realizedPnLUSD: ExactDecimalString
        var currentPriceUSD: ExactDecimalString
        var change24hPercent: ExactDecimalString?
        var updatedAt: Date?
        var changedBy: String?
    }

    struct TransactionRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var accountID: UUID?
        var destinationAccountID: UUID?
        var billID: UUID?
        var coinRecordID: UUID?
        var type: String
        var date: Date
        var createdAt: Date
        var note: String
        var tags: [String]
        var referenceNumber: String
        var categoryID: String?
        var billPeriodKey: String?
        var linkID: UUID?
        var amount: ExactDecimalString
        var feeAmount: ExactDecimalString?
        var feeCurrency: String
        var assetQuantity: ExactDecimalString?
        var fxRateUsed: ExactDecimalString?
        var marketFXRate: ExactDecimalString?
        var previousBalance: ExactDecimalString?
        var reconciledBalance: ExactDecimalString?
        var debtEntryID: UUID?
        var debtPortion: ExactDecimalString?
        var coolOffItemID: UUID?
        var accountName: String?
        var destinationName: String?
        var updatedAt: Date?
        var changedBy: String?
    }

    struct DebtPersonRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var aliases: [String]
        var contactIdentifier: String?
        var isArchived: Bool
        var createdAt: Date
        var updatedAt: Date?
        var changedBy: String?
    }

    struct DebtRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var personID: UUID?
        var direction: String
        var principal: ExactDecimalString
        var reason: String
        var dateLent: Date
        var dueDate: Date?
        var fundingAccountID: UUID?
        var sourceTransactionID: UUID?
        var isSettled: Bool
        var isForgiven: Bool
        var notes: String?
        var createdAt: Date
        var updatedAt: Date?
        var changedBy: String?
    }

    struct DebtPaymentRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var debtID: UUID?
        var amount: ExactDecimalString
        var date: Date
        var accountID: UUID?
        var transactionID: UUID?
        var note: String?
        var createdAt: Date
        var updatedAt: Date?
        var changedBy: String?
    }

    struct CoolOffRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var title: String
        var estimatedPrice: ExactDecimalString
        var categoryID: String
        var sourceNote: String?
        var durationHours: Int
        var createdAt: Date
        var unlockAt: Date
        var status: String
        var decidedAt: Date?
        var linkedTransactionID: UUID?
        var updatedAt: Date?
        var changedBy: String?
    }

    struct SavingsGoalRecord: SyncRecord, Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var target: ExactDecimalString
        var setAside: ExactDecimalString
        var createdAt: Date
        var updatedAt: Date?
        var changedBy: String?
    }

    struct RateRecord: Codable, Equatable, Sendable {
        var id: UUID
        var rate: ExactDecimalString
        var baseCurrencyCode: String
        var source: String
        var publishedAt: Date
        var fetchedAt: Date
    }
}

// MARK: Backing up

extension LedgerBackup {
    @MainActor
    init(of context: ModelContext, now: Date = .now) throws {
        createdAt = now
        baseCurrencyCode = AppDefaults.baseCurrencyCode
        accounts = try context.fetch(FetchDescriptor<Account>()).map(AccountRecord.init).sorted(by: Self.oldestFirst)
        bills = try context.fetch(FetchDescriptor<RecurringBill>()).map(BillRecord.init).sorted(by: Self.oldestFirst)
        coins = try context.fetch(FetchDescriptor<AssetHolding>()).map(CoinRecord.init).sorted(by: Self.oldestFirst)
        transactions = try context.fetch(FetchDescriptor<Transaction>()).map(TransactionRecord.init).sorted(by: Self.oldestFirst)
        rates = try context.fetch(FetchDescriptor<FXRateSnapshot>()).map {
            RateRecord(id: $0.id, rate: ExactDecimalString(text: $0.rateRaw), baseCurrencyCode: $0.baseCurrencyCode, source: $0.source,
                       publishedAt: $0.publishedAt, fetchedAt: $0.fetchedAt)
        }.sorted { ($0.fetchedAt, $0.id.uuidString) < ($1.fetchedAt, $1.id.uuidString) }
        debtPeople = try context.fetch(FetchDescriptor<DebtPerson>()).map(DebtPersonRecord.init).sorted(by: Self.oldestFirst)
        debts = try context.fetch(FetchDescriptor<DebtEntry>()).map(DebtRecord.init).sorted(by: Self.oldestFirst)
        debtPayments = try context.fetch(FetchDescriptor<DebtPayment>()).map(DebtPaymentRecord.init).sorted(by: Self.oldestFirst)
        coolOffs = try context.fetch(FetchDescriptor<CoolOffItem>()).map(CoolOffRecord.init).sorted(by: Self.oldestFirst)
        savingsGoals = try context.fetch(FetchDescriptor<SavingsGoal>()).map(SavingsGoalRecord.init).sorted(by: Self.oldestFirst)
    }

    /// The order records are written in, so the same ledger always makes the same file.
    static func oldestFirst<Record: SyncRecord>(_ a: Record, _ b: Record) -> Bool { (a.createdAt, a.id.uuidString) < (b.createdAt, b.id.uuidString) }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    var fileName: String {
        "CashSnap backup \(createdAt.formatted(.iso8601.year().month().day().dateSeparator(.dash).timeZone(separator: .omitted)).prefix(10)).json"
    }

    /// "6 accounts, 3 bills, 5 coins and 120 entries"
    var contents: String {
        func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number.formatted()) \(number == 1 ? one : many)" }
        var parts = [count(accounts.count { !isContainer($0) }, "account", "accounts"), count(bills.count, "bill", "bills")]
        if !coins.isEmpty { parts.append(count(coins.count, "coin", "coins")) }
        if let debts, !debts.isEmpty { parts.append(count(debts.count, "IOU", "IOUs")) }
        if let coolOffs, !coolOffs.isEmpty { parts.append(count(coolOffs.count, "paused purchase", "paused purchases")) }
        if let savingsGoals, !savingsGoals.isEmpty { parts.append(count(savingsGoals.count, "savings goal", "savings goals")) }
        parts.append(count(transactions.count, "entry", "entries"))
        return parts.formatted(.list(type: .and))
    }
    private func isContainer(_ account: AccountRecord) -> Bool { accounts.contains { $0.parentID == account.id } }
}

// One line per stored property. `ModelContext.commit()` compares these to tell whether a record really changed.

extension LedgerBackup.AccountRecord {
    init(_ model: Account) {
        self.init(id: model.id, parentID: model.parent?.id, name: model.name, kind: model.kindRaw, logoName: model.logoName, cardStyle: model.cardStyleRaw,
                  isSpendable: model.isSpendable, openingBalance: ExactDecimalString(text: model.openingBalanceRaw), sortOrder: model.sortOrder,
                  isArchived: model.isArchived, createdAt: model.createdAt, updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.BillRecord {
    init(_ model: RecurringBill) {
        self.init(id: model.id, fundingAccountID: model.fundingAccount?.id, name: model.name, category: model.categoryRaw, amount: ExactDecimalString(text: model.amountRaw),
                  currencyCode: model.currencyCode, billingCycle: model.billingCycleRaw, dueDay: model.dueDay, startDate: model.startDate,
                  autoLogExpense: model.autoLogExpense, isActive: model.isActive, notes: model.notes, lastLoggedPeriodKey: model.lastLoggedPeriodKey,
                  sortOrder: model.sortOrder, createdAt: model.createdAt, logoAssetName: model.logoAssetName,
                  fallbackSymbolName: model.fallbackSymbolName, logoImageData: model.logoImageData, updatedAt: model.updatedAt,
                  changedBy: model.lastModifiedByDeviceID, periodUpdatedAt: model.periodUpdatedAt)
    }
}

extension LedgerBackup.CoinRecord {
    init(_ model: AssetHolding) {
        self.init(id: model.id, coinID: model.coinID, symbol: model.symbol, name: model.name, assetClass: model.assetClassRaw,
                  isWatchlistOnly: model.isWatchlistOnly, sortOrder: model.sortOrder, createdAt: model.createdAt, priceUpdatedAt: model.priceUpdatedAt,
                  isSamplePrice: model.isSamplePrice, quantity: ExactDecimalString(text: model.quantityRaw), averageBuyPriceUSD: ExactDecimalString(text: model.averageBuyPriceUSDRaw),
                  realizedPnLUSD: ExactDecimalString(text: model.realizedPnLUSDRaw), currentPriceUSD: ExactDecimalString(text: model.currentPriceUSDRaw),
                  change24hPercent: model.change24hPercentRaw.map(ExactDecimalString.init(text:)), updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.TransactionRecord {
    init(_ model: Transaction) {
        func exact(_ text: String?) -> ExactDecimalString? { text.map(ExactDecimalString.init(text:)) }
        self.init(id: model.id, accountID: model.account?.id, destinationAccountID: model.destinationAccount?.id, billID: model.bill?.id,
                  coinRecordID: model.asset?.id, type: model.typeRaw, date: model.date, createdAt: model.createdAt, note: model.note, tags: model.tags,
                  referenceNumber: model.referenceNumber, categoryID: model.categoryID, billPeriodKey: model.billPeriodKey, linkID: model.linkID,
                  amount: ExactDecimalString(text: model.amountRaw), feeAmount: exact(model.feeAmountRaw), feeCurrency: model.feeCurrencyRaw,
                  assetQuantity: exact(model.assetQuantityRaw), fxRateUsed: exact(model.fxRateUsedRaw), marketFXRate: exact(model.marketFXRateRaw),
                  previousBalance: exact(model.previousBalanceRaw), reconciledBalance: exact(model.reconciledBalanceRaw), debtEntryID: model.debtEntryID,
                  debtPortion: exact(model.debtPortionRaw), coolOffItemID: model.coolOffItemID,
                  accountName: model.accountNameSnapshot, destinationName: model.destinationNameSnapshot, updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.DebtPersonRecord {
    init(_ model: DebtPerson) {
        self.init(id: model.id, name: model.displayName, aliases: model.matchAliases, contactIdentifier: model.contactIdentifier, isArchived: model.isArchived,
                  createdAt: model.createdAt, updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.DebtRecord {
    init(_ model: DebtEntry) {
        self.init(id: model.id, personID: model.person?.id, direction: model.directionRaw, principal: ExactDecimalString(text: model.principalAmountRaw), reason: model.reason,
                  dateLent: model.dateLent, dueDate: model.promisedDueDate, fundingAccountID: model.fundingAccountID, sourceTransactionID: model.sourceTransactionID,
                  isSettled: model.isSettled, isForgiven: model.isForgiven, notes: model.notes, createdAt: model.createdAt, updatedAt: model.updatedAt,
                  changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.DebtPaymentRecord {
    init(_ model: DebtPayment) {
        self.init(id: model.id, debtID: model.entry?.id, amount: ExactDecimalString(text: model.amountRaw), date: model.date, accountID: model.receivedAccountID,
                  transactionID: model.transactionID, note: model.note, createdAt: model.createdAt, updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.CoolOffRecord {
    init(_ model: CoolOffItem) {
        self.init(id: model.id, title: model.title, estimatedPrice: ExactDecimalString(text: model.estimatedPriceRaw), categoryID: model.categoryRaw,
                  sourceNote: model.sourceNote, durationHours: model.durationHours, createdAt: model.createdAt, unlockAt: model.unlockAt, status: model.statusRaw,
                  decidedAt: model.decidedAt, linkedTransactionID: model.linkedTransactionID, updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

extension LedgerBackup.SavingsGoalRecord {
    init(_ model: SavingsGoal) {
        self.init(id: model.id, name: model.name, target: ExactDecimalString(text: model.targetRaw), setAside: ExactDecimalString(text: model.setAsideRaw),
                  createdAt: model.createdAt, updatedAt: model.updatedAt, changedBy: model.lastModifiedByDeviceID)
    }
}

// MARK: Reading

extension LedgerBackup {
    /// Decodes and checks a file. Nothing reaches the ledger unless the whole file makes sense.
    static func read(_ data: Data) throws -> LedgerBackup {
        struct Header: Decodable { var format: String; var version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == formatName else { throw BackupError.notABackup }
        guard header.version <= currentVersion else { throw BackupError.newerVersion }
        guard let backup = try? decoder.decode(LedgerBackup.self, from: data) else { throw BackupError.damaged("something in it is missing or unreadable") }
        try backup.validate()
        return backup
    }

    /// Reads a file the person picked, which may sit outside the app's own folder.
    static func read(contentsOf url: URL) throws -> LedgerBackup {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        return try read(Data(contentsOf: url))
    }

    func validate() throws {
        func check(_ condition: Bool, _ reason: @autoclosure () -> String) throws { if !condition { throw BackupError.damaged(reason()) } }
        func isUnique(_ values: [some Hashable]) -> Bool { Set(values).count == values.count }
        func isNumber(_ number: ExactDecimalString?) -> Bool { number?.isValid ?? true }

        guard version >= 1 else { throw BackupError.damaged("its version isn’t valid") }
        guard baseCurrencyCode == AppDefaults.baseCurrencyCode else { throw BackupError.otherCurrency(baseCurrencyCode) }
        // Before version 5 the last account couldn't be deleted, so a file without any lost them.
        try check(!accounts.isEmpty || version >= 5, "it has no accounts")

        try check(isUnique(accounts.map(\.id)), "an account appears twice")
        try check(isUnique(bills.map(\.id)), "a bill appears twice")
        try check(isUnique(coins.map(\.id)) && isUnique(coins.map(\.coinID)), "a coin appears twice")
        try check(isUnique(transactions.map(\.id)), "an entry appears twice")
        try check(isUnique(rates.map(\.id)), "an exchange rate appears twice")

        let accountIDs = Set(accounts.map(\.id)), billIDs = Set(bills.map(\.id)), coinIDs = Set(coins.map(\.id))
        let pocketIDs = Set(accounts.filter { $0.parentID != nil }.map(\.id))
        func exists(_ id: UUID?, in ids: Set<UUID>) -> Bool { id.map(ids.contains) ?? true }
        for account in accounts {
            try check(exists(account.parentID, in: accountIDs), "a pocket points to a missing account")
            // One level only. This also rules out loops, which would never finish adding up.
            try check(account.parentID.map { !pocketIDs.contains($0) } ?? true, "a pocket sits inside another pocket")
            try check(AccountKind(rawValue: account.kind) != nil, "an account has an unknown type")
            try check(account.cardStyle.map { CardStyle(rawValue: $0) != nil } ?? true, "an account has an unknown card style")
            try check(isNumber(account.openingBalance), "an account has an unreadable amount")
        }
        for bill in bills {
            try check(exists(bill.fundingAccountID, in: accountIDs), "a bill points to a missing account")
            try check(BillCategory(rawValue: bill.category) != nil, "a bill has an unknown category")
            try check(BillingCycle(rawValue: bill.billingCycle) != nil, "a bill has an unknown cycle")
            try check((1...31).contains(bill.dueDay), "a bill has an impossible due day")
            try check(isNumber(bill.amount), "a bill has an unreadable amount")
        }
        for coin in coins {
            try check(AssetClass(rawValue: coin.assetClass) != nil, "a coin has an unknown type")
            try check([coin.quantity, coin.averageBuyPriceUSD, coin.realizedPnLUSD, coin.currentPriceUSD, coin.change24hPercent].allSatisfy(isNumber),
                      "a coin has an unreadable amount")
        }
        for row in transactions {
            try check(exists(row.accountID, in: accountIDs) && exists(row.destinationAccountID, in: accountIDs), "an entry points to a missing account")
            try check(exists(row.billID, in: billIDs), "an entry points to a missing bill")
            try check(exists(row.coinRecordID, in: coinIDs), "an entry points to a missing coin")
            try check(TransactionType(rawValue: row.type) != nil, "an entry has an unknown type")
            try check(FeeCurrency(rawValue: row.feeCurrency) != nil, "an entry has an unknown fee currency")
            try check([row.amount, row.feeAmount, row.assetQuantity, row.fxRateUsed, row.marketFXRate, row.previousBalance, row.reconciledBalance, row.debtPortion]
                .allSatisfy(isNumber), "an entry has an unreadable amount")
        }
        try check(rates.allSatisfy { isNumber($0.rate) }, "an exchange rate is unreadable")

        let people = debtPeople ?? [], debts = debts ?? [], payments = debtPayments ?? []
        try check(isUnique(people.map(\.id)) && isUnique(debts.map(\.id)) && isUnique(payments.map(\.id)), "an IOU appears twice")
        let peopleIDs = Set(people.map(\.id)), debtIDs = Set(debts.map(\.id)), rowIDs = Set(transactions.map(\.id))
        try check(debts.allSatisfy { $0.personID.map(peopleIDs.contains) ?? false }, "an IOU has no person")
        try check(payments.allSatisfy { $0.debtID.map(debtIDs.contains) ?? false }, "a repayment has no IOU")
        try check(debts.allSatisfy { exists($0.sourceTransactionID, in: rowIDs) } && payments.allSatisfy { exists($0.transactionID, in: rowIDs) }
            && transactions.allSatisfy { exists($0.debtEntryID, in: debtIDs) }, "an IOU points to a missing entry")
        try check(debts.allSatisfy { DebtDirection(rawValue: $0.direction) != nil }, "an IOU has an unknown direction")
        try check(debts.allSatisfy { isNumber($0.principal) } && payments.allSatisfy { isNumber($0.amount) }, "an IOU has an unreadable amount")

        let coolOffs = coolOffs ?? []
        try check(isUnique(coolOffs.map(\.id)), "a paused purchase appears twice")
        try check(coolOffs.allSatisfy { CoolOffStatus(rawValue: $0.status) != nil }, "a paused purchase has an unknown status")
        try check(coolOffs.allSatisfy { isNumber($0.estimatedPrice) }, "a paused purchase has an unreadable amount")

        let goals = savingsGoals ?? []
        try check(isUnique(goals.map(\.id)), "a savings goal appears twice")
        try check(goals.allSatisfy { isNumber($0.target) && isNumber($0.setAside) }, "a savings goal has an unreadable amount")
        // Less than nothing set aside would add to Safe to spend.
        try check(goals.allSatisfy { $0.target.value > 0 && $0.setAside.value >= 0 }, "a savings goal has an impossible amount")

        let dates = [createdAt] + accounts.map(\.createdAt) + bills.flatMap { [$0.startDate, $0.createdAt] }
            + coins.flatMap { [$0.createdAt, $0.priceUpdatedAt ?? $0.createdAt] } + transactions.flatMap { [$0.date, $0.createdAt] }
            + rates.flatMap { [$0.publishedAt, $0.fetchedAt] } + people.map(\.createdAt)
            + debts.flatMap { [$0.dateLent, $0.dueDate ?? $0.dateLent, $0.createdAt] } + payments.flatMap { [$0.date, $0.createdAt] }
            + coolOffs.flatMap { [$0.createdAt, $0.unlockAt, $0.decidedAt ?? $0.createdAt] } + goals.map(\.createdAt)
        try check(dates.allSatisfy { (Date.distantPast...Date.distantFuture).contains($0) }, "a date is out of range")
    }
}

// MARK: Restoring

extension LedgerBackup {
    /// Replaces the whole ledger, or changes nothing.
    ///
    /// Everything happens in one save, which SQLite commits whole or not at all. Records already
    /// here are updated in place: deleting one and adding another with the same unique id in a
    /// single save would make SwiftData merge the two. Nothing awaits, so autosave can't run halfway.
    @MainActor
    func restore(into context: ModelContext, beforeSaving: () throws -> Void = {}) throws {
        try validate()
        // Whatever was pending belongs to the current ledger, not to this restore.
        if context.hasChanges { try context.save() }
        do {
            try replaceEverything(in: context)
            // An older copy must not quietly merge into a newer ledger. The next sync asks which one to keep.
            try context.fetch(FetchDescriptor<DeletedRecord>()).forEach(context.delete)
            let identity = try LedgerIdentity.current(in: context)
            identity.ledgerID = UUID()
            identity.isPristine = false
            try beforeSaving()
            try context.save()
        } catch {
            context.rollback()
            throw BackupError.notSaved
        }
    }

    /// Ids of the records that are already as they should be. A coin or bill under another id shows as a difference.
    private static func unchanged<Model, Record: SyncRecord>(_ models: [Model], _ record: (Model) -> Record, _ wanted: [Record]) -> Set<UUID> {
        let wanted = Dictionary(wanted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(models.map(record).filter { wanted[$0.id] == $0 }.map(\.id))
    }

    /// Puts every record in place without saving. Also how a merged ledger reaches the store.
    @MainActor
    func replaceEverything(in context: ModelContext) throws {
        let oldAccounts = try context.fetch(FetchDescriptor<Account>())
        let oldBills = try context.fetch(FetchDescriptor<RecurringBill>())
        let oldCoins = try context.fetch(FetchDescriptor<AssetHolding>())
        let oldRows = try context.fetch(FetchDescriptor<Transaction>())
        let oldRates = try context.fetch(FetchDescriptor<FXRateSnapshot>())
        let oldPeople = try context.fetch(FetchDescriptor<DebtPerson>())
        let oldDebts = try context.fetch(FetchDescriptor<DebtEntry>())
        let oldPayments = try context.fetch(FetchDescriptor<DebtPayment>())
        let oldCoolOffs = try context.fetch(FetchDescriptor<CoolOffItem>())
        let oldGoals = try context.fetch(FetchDescriptor<SavingsGoal>())

        // Left alone, because linking thousands of rows again takes seconds.
        let sameRows = Self.unchanged(oldRows, TransactionRecord.init, transactions)

        // Unlink first: accounts and coins refuse deletion while anything still points to them.
        for row in oldRows where !sameRows.contains(row.id) { row.account = nil; row.destinationAccount = nil; row.bill = nil; row.asset = nil }
        for bill in oldBills { bill.fundingAccount = nil }
        for account in oldAccounts { account.parent = nil }
        for payment in oldPayments { payment.entry = nil }
        for debt in oldDebts { debt.person = nil }

        /// Matches old records to new ones, deletes the old ones left over, and returns the matches.
        func keep<Model: PersistentModel, Key: Hashable>(_ old: [Model], by key: (Model) -> Key, in keys: some Sequence<Key>) -> [Key: Model] {
            let wanted = Set(keys)
            old.filter { !wanted.contains(key($0)) }.forEach(context.delete)
            return Dictionary(old.filter { wanted.contains(key($0)) }.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        }
        func model<Model: PersistentModel>(_ existing: Model?, orNew make: () -> Model) -> Model {
            if let existing { return existing }
            let new = make()
            context.insert(new)
            return new
        }

        let keptRows = keep(oldRows, by: \.id, in: transactions.map(\.id))
        let keptBills = keep(oldBills, by: \.id, in: bills.map(\.id))
        // By coin, not by id: the same coin has another id in another install, and `coinID` is unique too.
        let keptCoins = keep(oldCoins, by: \.coinID, in: coins.map(\.coinID))
        let keptAccounts = keep(oldAccounts, by: \.id, in: accounts.map(\.id))
        let keptPayments = keep(oldPayments, by: \.id, in: (debtPayments ?? []).map(\.id))
        let keptDebts = keep(oldDebts, by: \.id, in: (debts ?? []).map(\.id))
        let keptPeople = keep(oldPeople, by: \.id, in: (debtPeople ?? []).map(\.id))
        let keptCoolOffs = keep(oldCoolOffs, by: \.id, in: (coolOffs ?? []).map(\.id))
        let keptGoals = keep(oldGoals, by: \.id, in: (savingsGoals ?? []).map(\.id))
        let keptRates = keep(oldRates, by: \.id, in: rates.map(\.id))

        var accountsByID: [UUID: Account] = [:], billsByID: [UUID: RecurringBill] = [:], coinsByID: [UUID: AssetHolding] = [:]
        for record in accounts {
            let account = model(keptAccounts[record.id]) { Account(name: record.name, kind: .cash) }
            account.id = record.id
            account.name = record.name
            account.kind = AccountKind(rawValue: record.kind) ?? .cash
            account.logoName = record.logoName
            if let style = record.cardStyle.flatMap(CardStyle.init) { account.cardStyle = style } else if account.cardStyleRaw != nil { account.cardStyle = .slate }
            account.isSpendable = record.isSpendable
            account.openingBalance = record.openingBalance.value
            account.sortOrder = record.sortOrder
            account.isArchived = record.isArchived
            account.createdAt = record.createdAt
            account.updatedAt = record.updatedAt ?? record.createdAt
            account.lastModifiedByDeviceID = record.changedBy ?? ""
            accountsByID[record.id] = account
        }
        for record in accounts { accountsByID[record.id]?.parent = record.parentID.flatMap { accountsByID[$0] } }

        for record in bills {
            let cycle = BillingCycle(rawValue: record.billingCycle) ?? .monthly
            let bill = model(keptBills[record.id]) { RecurringBill(name: record.name, category: .other, amount: 0, dueDay: record.dueDay) }
            bill.reschedule(cycle: cycle, dueDay: record.dueDay, startDate: record.startDate)
            bill.id = record.id
            bill.name = record.name
            bill.category = BillCategory(rawValue: record.category) ?? .other
            bill.amount = record.amount.value
            bill.currencyCode = record.currencyCode
            bill.autoLogExpense = record.autoLogExpense
            bill.isActive = record.isActive
            bill.notes = record.notes
            // After `reschedule`, which clears it when the cycle changes.
            bill.lastLoggedPeriodKey = record.lastLoggedPeriodKey
            bill.sortOrder = record.sortOrder
            bill.createdAt = record.createdAt
            bill.updatedAt = record.updatedAt ?? record.createdAt
            bill.lastModifiedByDeviceID = record.changedBy ?? ""
            bill.periodUpdatedAt = record.periodUpdatedAt
            bill.logoAssetName = record.logoAssetName
            bill.fallbackSymbolName = record.fallbackSymbolName
            bill.logoImageData = record.logoImageData
            bill.fundingAccount = record.fundingAccountID.flatMap { accountsByID[$0] }
            billsByID[record.id] = bill
        }

        for record in coins {
            let coin = model(keptCoins[record.coinID]) { AssetHolding(coinID: record.coinID, symbol: record.symbol, name: record.name) }
            coin.id = record.id
            coin.symbol = record.symbol
            coin.name = record.name
            coin.assetClass = AssetClass(rawValue: record.assetClass) ?? .crypto
            coin.isWatchlistOnly = record.isWatchlistOnly
            coin.sortOrder = record.sortOrder
            coin.createdAt = record.createdAt
            coin.updatedAt = record.updatedAt ?? record.createdAt
            coin.lastModifiedByDeviceID = record.changedBy ?? ""
            coin.priceUpdatedAt = record.priceUpdatedAt
            coin.isSamplePrice = record.isSamplePrice
            coin.quantity = record.quantity.value
            coin.averageBuyPriceUSD = record.averageBuyPriceUSD.value
            coin.realizedPnLUSD = record.realizedPnLUSD.value
            coin.currentPriceUSD = record.currentPriceUSD.value
            coin.change24hPercent = record.change24hPercent?.value
            coinsByID[record.id] = coin
        }

        for record in transactions where !sameRows.contains(record.id) {
            let row = model(keptRows[record.id]) { Transaction(type: .expense, amount: 0) }
            row.id = record.id
            row.type = TransactionType(rawValue: record.type) ?? .expense
            row.date = record.date
            row.createdAt = record.createdAt
            row.updatedAt = record.updatedAt ?? record.createdAt
            row.lastModifiedByDeviceID = record.changedBy ?? ""
            row.note = record.note
            row.tags = record.tags
            row.referenceNumber = record.referenceNumber
            row.categoryID = record.categoryID
            row.billPeriodKey = record.billPeriodKey
            row.linkID = record.linkID
            row.amount = record.amount.value
            row.feeAmount = record.feeAmount?.value
            row.feeCurrency = FeeCurrency(rawValue: record.feeCurrency) ?? .base
            row.assetQuantity = record.assetQuantity?.value
            row.fxRateUsed = record.fxRateUsed?.value
            row.marketFXRate = record.marketFXRate?.value
            row.previousBalance = record.previousBalance?.value
            row.reconciledBalance = record.reconciledBalance?.value
            row.debtEntryID = record.debtEntryID
            row.debtPortion = record.debtPortion?.value
            row.coolOffItemID = record.coolOffItemID
            row.accountNameSnapshot = record.accountName
            row.destinationNameSnapshot = record.destinationName
            row.account = record.accountID.flatMap { accountsByID[$0] }
            row.destinationAccount = record.destinationAccountID.flatMap { accountsByID[$0] }
            row.bill = record.billID.flatMap { billsByID[$0] }
            row.asset = record.coinRecordID.flatMap { coinsByID[$0] }
        }

        var peopleByID: [UUID: DebtPerson] = [:], debtsByID: [UUID: DebtEntry] = [:]
        for record in debtPeople ?? [] {
            let person = model(keptPeople[record.id]) { DebtPerson(displayName: record.name) }
            person.id = record.id
            person.displayName = record.name
            person.matchAliases = record.aliases
            person.contactIdentifier = record.contactIdentifier
            person.isArchived = record.isArchived
            person.createdAt = record.createdAt
            person.updatedAt = record.updatedAt ?? record.createdAt
            person.lastModifiedByDeviceID = record.changedBy ?? ""
            peopleByID[record.id] = person
        }
        for record in debts ?? [] {
            let debt = model(keptDebts[record.id]) { DebtEntry(principalAmount: 0, reason: "", dateLent: record.dateLent) }
            debt.id = record.id
            debt.direction = DebtDirection(rawValue: record.direction) ?? .owedToMe
            debt.principalAmount = record.principal.value
            debt.reason = record.reason
            debt.dateLent = record.dateLent
            debt.promisedDueDate = record.dueDate
            debt.fundingAccountID = record.fundingAccountID
            debt.sourceTransactionID = record.sourceTransactionID
            debt.isSettled = record.isSettled
            debt.isForgiven = record.isForgiven
            debt.notes = record.notes
            debt.createdAt = record.createdAt
            debt.updatedAt = record.updatedAt ?? record.createdAt
            debt.lastModifiedByDeviceID = record.changedBy ?? ""
            debt.person = record.personID.flatMap { peopleByID[$0] }
            debtsByID[record.id] = debt
        }
        for record in debtPayments ?? [] {
            let payment = model(keptPayments[record.id]) { DebtPayment(amount: 0, date: record.date) }
            payment.id = record.id
            payment.amount = record.amount.value
            payment.date = record.date
            payment.receivedAccountID = record.accountID
            payment.transactionID = record.transactionID
            payment.note = record.note
            payment.createdAt = record.createdAt
            payment.updatedAt = record.updatedAt ?? record.createdAt
            payment.lastModifiedByDeviceID = record.changedBy ?? ""
            payment.entry = record.debtID.flatMap { debtsByID[$0] }
        }

        for record in coolOffs ?? [] {
            let item = model(keptCoolOffs[record.id]) { CoolOffItem(title: record.title, estimatedPricePHP: 0) }
            item.id = record.id
            item.title = record.title
            item.estimatedPricePHP = record.estimatedPrice.value
            item.categoryRaw = record.categoryID
            item.sourceNote = record.sourceNote
            item.durationHours = record.durationHours
            item.createdAt = record.createdAt
            item.unlockAt = record.unlockAt
            item.restoreDecision(statusRaw: record.status, decidedAt: record.decidedAt, linkedTransactionID: record.linkedTransactionID)
            item.notificationIdentifier = CoolOffReminder.identifier(for: record.id)
            item.updatedAt = record.updatedAt ?? record.createdAt
            item.lastModifiedByDeviceID = record.changedBy ?? ""
        }

        for record in savingsGoals ?? [] {
            let goal = model(keptGoals[record.id]) { SavingsGoal(name: record.name, target: 0) }
            goal.id = record.id
            goal.name = record.name
            goal.target = record.target.value
            goal.setAside = record.setAside.value
            goal.createdAt = record.createdAt
            goal.updatedAt = record.updatedAt ?? record.createdAt
            goal.lastModifiedByDeviceID = record.changedBy ?? ""
        }

        // A stored rate is never edited, so one that is already here is already right, except for its age.
        for record in rates {
            let rate = model(keptRates[record.id]) {
                FXRateSnapshot(rate: record.rate.value, source: record.source, publishedAt: record.publishedAt, fetchedAt: record.fetchedAt)
            }
            rate.id = record.id
            rate.baseCurrencyCode = record.baseCurrencyCode
            rate.source = record.source
            rate.publishedAt = record.publishedAt
            rate.fetchedAt = record.fetchedAt
        }
    }
}
