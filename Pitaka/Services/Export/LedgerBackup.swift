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
        case .notABackup: "That file isn’t a Pitaka backup. Choose a file made with Back up."
        case .newerVersion: "This backup comes from a newer version of Pitaka. Update the app, then try again."
        case let .otherCurrency(code):
            "This backup is in \(code), but Pitaka is set to \(AppDefaults.baseCurrencyCode). Restoring would mislabel every amount, so nothing was changed."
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
    static let currentVersion = 1

    var format = formatName
    var version = currentVersion
    var createdAt: Date
    var baseCurrencyCode: String
    var accounts: [AccountRecord]
    var bills: [BillRecord]
    var coins: [CoinRecord]
    var transactions: [TransactionRecord]
    var rates: [RateRecord]

    struct AccountRecord: Codable, Equatable, Sendable {
        var id: UUID
        var parentID: UUID?
        var name: String
        var kind: String
        var logoName: String?
        var cardStyle: String?
        var isSpendable: Bool
        var openingBalance: String
        var sortOrder: Int
        var isArchived: Bool
        var createdAt: Date
    }

    struct BillRecord: Codable, Equatable, Sendable {
        var id: UUID
        var fundingAccountID: UUID?
        var name: String
        var category: String
        var amount: String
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
    }

    struct CoinRecord: Codable, Equatable, Sendable {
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
        var quantity: String
        var averageBuyPriceUSD: String
        var realizedPnLUSD: String
        var currentPriceUSD: String
        var change24hPercent: String?
    }

    struct TransactionRecord: Codable, Equatable, Sendable {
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
        var amount: String
        var feeAmount: String?
        var feeCurrency: String
        var assetQuantity: String?
        var fxRateUsed: String?
        var marketFXRate: String?
        var previousBalance: String?
        var reconciledBalance: String?
    }

    struct RateRecord: Codable, Equatable, Sendable {
        var id: UUID
        var rate: String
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
        accounts = try context.fetch(FetchDescriptor<Account>()).map {
            AccountRecord(id: $0.id, parentID: $0.parent?.id, name: $0.name, kind: $0.kindRaw, logoName: $0.logoName, cardStyle: $0.cardStyleRaw,
                          isSpendable: $0.isSpendable, openingBalance: $0.openingBalanceRaw, sortOrder: $0.sortOrder,
                          isArchived: $0.isArchived, createdAt: $0.createdAt)
        }.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        bills = try context.fetch(FetchDescriptor<RecurringBill>()).map {
            BillRecord(id: $0.id, fundingAccountID: $0.fundingAccount?.id, name: $0.name, category: $0.categoryRaw, amount: $0.amountRaw,
                       currencyCode: $0.currencyCode, billingCycle: $0.billingCycleRaw, dueDay: $0.dueDay, startDate: $0.startDate,
                       autoLogExpense: $0.autoLogExpense, isActive: $0.isActive, notes: $0.notes, lastLoggedPeriodKey: $0.lastLoggedPeriodKey,
                       sortOrder: $0.sortOrder, createdAt: $0.createdAt, logoAssetName: $0.logoAssetName,
                       fallbackSymbolName: $0.fallbackSymbolName, logoImageData: $0.logoImageData)
        }.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        coins = try context.fetch(FetchDescriptor<AssetHolding>()).map {
            CoinRecord(id: $0.id, coinID: $0.coinID, symbol: $0.symbol, name: $0.name, assetClass: $0.assetClassRaw,
                       isWatchlistOnly: $0.isWatchlistOnly, sortOrder: $0.sortOrder, createdAt: $0.createdAt, priceUpdatedAt: $0.priceUpdatedAt,
                       isSamplePrice: $0.isSamplePrice, quantity: $0.quantityRaw, averageBuyPriceUSD: $0.averageBuyPriceUSDRaw,
                       realizedPnLUSD: $0.realizedPnLUSDRaw, currentPriceUSD: $0.currentPriceUSDRaw, change24hPercent: $0.change24hPercentRaw)
        }.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        transactions = try context.fetch(FetchDescriptor<Transaction>()).map {
            TransactionRecord(id: $0.id, accountID: $0.account?.id, destinationAccountID: $0.destinationAccount?.id, billID: $0.bill?.id,
                              coinRecordID: $0.asset?.id, type: $0.typeRaw, date: $0.date, createdAt: $0.createdAt, note: $0.note, tags: $0.tags,
                              referenceNumber: $0.referenceNumber, categoryID: $0.categoryID, billPeriodKey: $0.billPeriodKey, linkID: $0.linkID,
                              amount: $0.amountRaw, feeAmount: $0.feeAmountRaw, feeCurrency: $0.feeCurrencyRaw, assetQuantity: $0.assetQuantityRaw,
                              fxRateUsed: $0.fxRateUsedRaw, marketFXRate: $0.marketFXRateRaw, previousBalance: $0.previousBalanceRaw,
                              reconciledBalance: $0.reconciledBalanceRaw)
        }.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        rates = try context.fetch(FetchDescriptor<FXRateSnapshot>()).map {
            RateRecord(id: $0.id, rate: $0.rateRaw, baseCurrencyCode: $0.baseCurrencyCode, source: $0.source,
                       publishedAt: $0.publishedAt, fetchedAt: $0.fetchedAt)
        }.sorted { ($0.fetchedAt, $0.id.uuidString) < ($1.fetchedAt, $1.id.uuidString) }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    var fileName: String {
        "Pitaka backup \(createdAt.formatted(.iso8601.year().month().day().dateSeparator(.dash).timeZone(separator: .omitted)).prefix(10)).json"
    }

    /// "6 accounts, 3 bills, 5 coins and 120 entries"
    var contents: String {
        func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number.formatted()) \(number == 1 ? one : many)" }
        var parts = [count(accounts.count { !isContainer($0) }, "account", "accounts"), count(bills.count, "bill", "bills")]
        if !coins.isEmpty { parts.append(count(coins.count, "coin", "coins")) }
        parts.append(count(transactions.count, "entry", "entries"))
        return parts.formatted(.list(type: .and))
    }
    private func isContainer(_ account: AccountRecord) -> Bool { accounts.contains { $0.parentID == account.id } }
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
        func isNumber(_ text: String?) -> Bool { text.map { $0.count <= 200 && $0.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil } ?? true }

        guard version >= 1 else { throw BackupError.damaged("its version isn’t valid") }
        guard baseCurrencyCode == AppDefaults.baseCurrencyCode else { throw BackupError.otherCurrency(baseCurrencyCode) }
        try check(!accounts.isEmpty, "it has no accounts")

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
            try check([row.amount, row.feeAmount, row.assetQuantity, row.fxRateUsed, row.marketFXRate, row.previousBalance, row.reconciledBalance]
                .allSatisfy(isNumber), "an entry has an unreadable amount")
        }
        try check(rates.allSatisfy { isNumber($0.rate) }, "an exchange rate is unreadable")

        let dates = [createdAt] + accounts.map(\.createdAt) + bills.flatMap { [$0.startDate, $0.createdAt] }
            + coins.flatMap { [$0.createdAt, $0.priceUpdatedAt ?? $0.createdAt] } + transactions.flatMap { [$0.date, $0.createdAt] }
            + rates.flatMap { [$0.publishedAt, $0.fetchedAt] }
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
            try beforeSaving()
            try context.save()
        } catch {
            context.rollback()
            throw BackupError.notSaved
        }
    }

    @MainActor
    private func replaceEverything(in context: ModelContext) throws {
        let oldAccounts = try context.fetch(FetchDescriptor<Account>())
        let oldBills = try context.fetch(FetchDescriptor<RecurringBill>())
        let oldCoins = try context.fetch(FetchDescriptor<AssetHolding>())
        let oldRows = try context.fetch(FetchDescriptor<Transaction>())
        let oldRates = try context.fetch(FetchDescriptor<FXRateSnapshot>())

        // Unlink first: accounts and coins refuse deletion while anything still points to them.
        for row in oldRows { row.account = nil; row.destinationAccount = nil; row.bill = nil; row.asset = nil }
        for bill in oldBills { bill.fundingAccount = nil }
        for account in oldAccounts { account.parent = nil }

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
            account.openingBalance = DecimalStorage.decode(record.openingBalance)
            account.sortOrder = record.sortOrder
            account.isArchived = record.isArchived
            account.createdAt = record.createdAt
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
            bill.amount = DecimalStorage.decode(record.amount)
            bill.currencyCode = record.currencyCode
            bill.autoLogExpense = record.autoLogExpense
            bill.isActive = record.isActive
            bill.notes = record.notes
            // After `reschedule`, which clears it when the cycle changes.
            bill.lastLoggedPeriodKey = record.lastLoggedPeriodKey
            bill.sortOrder = record.sortOrder
            bill.createdAt = record.createdAt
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
            coin.priceUpdatedAt = record.priceUpdatedAt
            coin.isSamplePrice = record.isSamplePrice
            coin.quantity = DecimalStorage.decode(record.quantity)
            coin.averageBuyPriceUSD = DecimalStorage.decode(record.averageBuyPriceUSD)
            coin.realizedPnLUSD = DecimalStorage.decode(record.realizedPnLUSD)
            coin.currentPriceUSD = DecimalStorage.decode(record.currentPriceUSD)
            coin.change24hPercent = DecimalStorage.decode(record.change24hPercent)
            coinsByID[record.id] = coin
        }

        for record in transactions {
            let row = model(keptRows[record.id]) { Transaction(type: .expense, amount: 0) }
            row.id = record.id
            row.type = TransactionType(rawValue: record.type) ?? .expense
            row.date = record.date
            row.createdAt = record.createdAt
            row.note = record.note
            row.tags = record.tags
            row.referenceNumber = record.referenceNumber
            row.categoryID = record.categoryID
            row.billPeriodKey = record.billPeriodKey
            row.linkID = record.linkID
            row.amount = DecimalStorage.decode(record.amount)
            row.feeAmount = DecimalStorage.decode(record.feeAmount)
            row.feeCurrency = FeeCurrency(rawValue: record.feeCurrency) ?? .base
            row.assetQuantity = DecimalStorage.decode(record.assetQuantity)
            row.fxRateUsed = DecimalStorage.decode(record.fxRateUsed)
            row.marketFXRate = DecimalStorage.decode(record.marketFXRate)
            row.previousBalance = DecimalStorage.decode(record.previousBalance)
            row.reconciledBalance = DecimalStorage.decode(record.reconciledBalance)
            row.account = record.accountID.flatMap { accountsByID[$0] }
            row.destinationAccount = record.destinationAccountID.flatMap { accountsByID[$0] }
            row.bill = record.billID.flatMap { billsByID[$0] }
            row.asset = record.coinRecordID.flatMap { coinsByID[$0] }
        }

        // A stored rate is never edited, so one that is already here is already right, except for its age.
        for record in rates {
            let rate = model(keptRates[record.id]) {
                FXRateSnapshot(rate: DecimalStorage.decode(record.rate), source: record.source, publishedAt: record.publishedAt, fetchedAt: record.fetchedAt)
            }
            rate.id = record.id
            rate.baseCurrencyCode = record.baseCurrencyCode
            rate.source = record.source
            rate.publishedAt = record.publishedAt
            rate.fetchedAt = record.fetchedAt
        }
    }
}
