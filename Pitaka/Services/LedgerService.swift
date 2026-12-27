import Foundation
import SwiftData

enum LedgerError: LocalizedError, Equatable {
    case amountRequired
    case nameRequired
    case accountRequired
    case sameAccount
    case assetRequired
    case quantityRequired
    case rateRequired
    case feeInvalid
    case sameAsset
    case notEnoughCoins(symbol: String, held: Decimal, needed: Decimal, date: Date)
    case noDifference
    case notEditable
    case accountInUse
    case useAPocket(name: String)
    case cannotHoldPockets(name: String)
    case billAlreadyLogged(name: String)
    case billNeedsAccount(name: String)
    case billNeedsRate(name: String)
    case accountNotEmpty(balance: Decimal)
    case assetHasTrades(symbol: String)

    var errorDescription: String? {
        switch self {
        case .amountRequired: "Enter an amount above zero."
        case .nameRequired: "Enter a name."
        case .accountRequired: "Choose an account."
        case .sameAccount: "Choose two different accounts."
        case .assetRequired: "Choose a coin."
        case .quantityRequired: "Enter how many coins changed hands."
        case .rateRequired: "Enter the exchange rate you got."
        case .feeInvalid: "The fee must be smaller than the amount it was taken from."
        case .sameAsset: "Choose two different coins."
        case let .notEnoughCoins(symbol, held, needed, date):
            "This needs \(Format.quantity(needed)) \(symbol), but you held \(Format.quantity(held)) on \(date.formatted(date: .abbreviated, time: .omitted)). Log the earlier buy first, or change the date or quantity."
        case .noDifference: "The actual balance already matches the ledger."
        case .notEditable: "This entry can’t be edited. Delete it and log it again."
        case let .useAPocket(name): "Choose a pocket inside \(name)."
        case let .cannotHoldPockets(name): "\(name) can’t hold pockets because it already has its own money or is a pocket itself."
        case let .billAlreadyLogged(name): "\(name) is already logged for this period."
        case let .billNeedsAccount(name): "Choose the account that pays for \(name) first."
        case let .billNeedsRate(name): "\(name) is billed in dollars, and there’s no live exchange rate yet. Go online and pull down to update, then try again."
        case .accountInUse: "This account has transactions or pockets, so it can’t be deleted. Archive it instead."
        case let .accountNotEmpty(balance):
            "Move or reconcile the remaining \(Format.money(balance)) before archiving."
        case let .assetHasTrades(symbol): "Delete the \(symbol) trades in Activity first."
        }
    }
}

/// Everything needed to write one ledger row.
struct TransactionDraft {
    var type: TransactionType
    var amount: Decimal
    var date: Date = .now
    var account: Account?
    var destinationAccount: Account?
    var categoryID: String?
    var bill: RecurringBill?
    var billPeriodKey: String?
    var asset: AssetHolding?
    var assetQuantity: Decimal?
    var feeAmount: Decimal?
    var feeCurrency: FeeCurrency = .base
    var fxRateUsed: Decimal?
    var marketFXRate: Decimal?
    var note = ""
    var tags: [String] = []
    var referenceNumber = ""
}

/// Everything the bill editor can change.
struct BillDraft {
    var name = ""
    var category = BillCategory.subscription
    var amount: Decimal = 0
    var currencyCode = AppDefaults.baseCurrencyCode
    var cycle = BillingCycle.monthly
    var dueDay = 1
    var startDate = Date.now
    var fundingAccount: Account?
    var autoLogExpense = false
    var isActive = true
    var notes = ""
    var logoAssetName: String?
    var logoImageData: Data?
    var symbolName = BillBadge.automaticSymbol
}

/// Coin-to-coin swap, stored as a linked sell and buy at the same dollar value.
struct ConversionDraft {
    var from: AssetHolding
    var fromQuantity: Decimal
    var to: AssetHolding
    var toQuantity: Decimal
    var valueUSD: Decimal
    var fxRate: Decimal
    /// Fee in units of the received coin.
    var feeAmount: Decimal?
    var date: Date = .now
    var note = ""
    var tags: [String] = []
    var referenceNumber = ""
}

/// The only code that writes to the ledger. Every method validates before it mutates.
@MainActor
struct LedgerService {
    let context: ModelContext

    // MARK: Transactions

    @discardableResult
    func save(_ draft: TransactionDraft, editing existing: Transaction? = nil) throws -> Transaction {
        if let existing, existing.type == .adjustment || existing.linkID != nil { throw LedgerError.notEditable }
        try validate(draft)
        try ensureNotLogged(draft, excluding: existing?.id)

        let createdAt = existing?.createdAt ?? .now
        let previousAsset = existing?.asset
        var positions: [(AssetHolding, HoldingMath.Position)] = []
        if draft.type.isCrypto, let asset = draft.asset {
            let trade = HoldingMath.Trade(draft: draft, createdAt: createdAt)
            positions.append((asset, try position(of: asset, excluding: [existing?.id], adding: [trade])))
        }
        if let previousAsset, previousAsset.id != draft.asset?.id {
            positions.append((previousAsset, try position(of: previousAsset, excluding: [existing?.id])))
        }

        let transaction = existing ?? Transaction(type: draft.type, amount: draft.amount)
        if existing == nil { context.insert(transaction) }
        fill(transaction, from: draft)
        transaction.createdAt = createdAt
        positions.forEach { apply($0.1, to: $0.0) }
        try context.save()
        return transaction
    }

    /// Several everyday entries in one save: all of them or none. Not for coins, which depend on each other.
    func saveTogether(_ drafts: [TransactionDraft]) throws {
        for draft in drafts {
            guard [.expense, .income, .transfer].contains(draft.type) else { throw LedgerError.notEditable }
            try validate(draft)
        }
        for draft in drafts {
            let transaction = Transaction(type: draft.type, amount: draft.amount)
            context.insert(transaction)
            fill(transaction, from: draft)
        }
        do { try context.save() } catch {
            // Otherwise unsaved rows could still be written later, after the person was told it failed.
            context.rollback()
            throw error
        }
    }

    private func fill(_ transaction: Transaction, from draft: TransactionDraft) {
        transaction.type = draft.type
        transaction.amount = draft.amount
        transaction.date = draft.date
        transaction.account = draft.account
        transaction.destinationAccount = draft.type == .transfer ? draft.destinationAccount : nil
        transaction.categoryID = draft.categoryID
        transaction.bill = draft.type == .recurringBill ? draft.bill : nil
        transaction.billPeriodKey = draft.type == .recurringBill ? draft.billPeriodKey : nil
        transaction.asset = draft.type.isCrypto ? draft.asset : nil
        transaction.assetQuantity = draft.type.isCrypto ? draft.assetQuantity : nil
        transaction.fxRateUsed = draft.type.isCrypto || draft.type == .recurringBill ? draft.fxRateUsed : nil
        transaction.marketFXRate = draft.type.isCrypto ? draft.marketFXRate : nil
        transaction.feeAmount = (draft.feeAmount ?? 0) > 0 ? draft.feeAmount : nil
        transaction.feeCurrency = draft.feeCurrency
        transaction.note = draft.note.trimmed
        transaction.tags = draft.tags
        transaction.referenceNumber = draft.referenceNumber.trimmed
    }

    func convert(_ draft: ConversionDraft) throws {
        guard draft.from.id != draft.to.id else { throw LedgerError.sameAsset }
        guard draft.fromQuantity > 0, draft.toQuantity > 0 else { throw LedgerError.quantityRequired }
        guard draft.valueUSD > 0 else { throw LedgerError.amountRequired }
        guard draft.fxRate > 0 else { throw LedgerError.rateRequired }

        func leg(_ type: TransactionType, _ asset: AssetHolding, _ quantity: Decimal) -> TransactionDraft {
            TransactionDraft(type: type, amount: draft.valueUSD * draft.fxRate, date: draft.date,
                             asset: asset, assetQuantity: quantity, fxRateUsed: draft.fxRate,
                             marketFXRate: draft.fxRate, note: draft.note, tags: draft.tags,
                             referenceNumber: draft.referenceNumber)
        }
        let sell = leg(.cryptoSell, draft.from, draft.fromQuantity)
        var buy = leg(.cryptoBuy, draft.to, draft.toQuantity)
        buy.feeAmount = draft.feeAmount
        buy.feeCurrency = .token
        try validate(sell)
        try validate(buy)
        // Prove both halves are possible before writing either one.
        _ = try position(of: draft.from, adding: [.init(draft: sell, createdAt: .now)])
        _ = try position(of: draft.to, adding: [.init(draft: buy, createdAt: .now)])

        let link = UUID()
        let first = try save(sell)
        let second = try save(buy)
        first.linkID = link
        second.linkID = link
        try context.save()
    }

    /// Records the gap between the ledger and the balance shown in the real app or wallet.
    @discardableResult
    func reconcile(_ account: Account, actualBalance: Decimal, note: String = "", date: Date = .now) throws -> Transaction {
        try requirePostable(account)
        let before = account.balance
        let difference = actualBalance - before
        guard difference != 0 else { throw LedgerError.noDifference }
        let transaction = Transaction(type: .adjustment, amount: difference, date: date)
        context.insert(transaction)
        transaction.account = account
        transaction.previousBalance = before
        transaction.reconciledBalance = actualBalance
        transaction.note = note.trimmed
        try context.save()
        return transaction
    }

    /// Note, tags and reference stay editable even on audit entries.
    func updateDetails(of transaction: Transaction, note: String, tags: [String], reference: String) throws {
        for row in linkedRows(of: transaction) {
            row.note = note.trimmed
            row.tags = tags
            row.referenceNumber = reference.trimmed
        }
        try context.save()
    }

    /// Deletes a row, and the other half if it is part of a conversion.
    func delete(_ transaction: Transaction) throws {
        let rows = linkedRows(of: transaction)
        let removed = rows.map { Optional($0.id) }
        var assets: [AssetHolding] = []
        for asset in rows.compactMap(\.asset) where !assets.contains(where: { $0.id == asset.id }) { assets.append(asset) }
        let positions = try assets.map { ($0, try position(of: $0, excluding: removed)) }
        rows.forEach(reopenBill)
        rows.forEach(context.delete)
        positions.forEach { apply($0.1, to: $0.0) }
        try context.save()
    }

    // MARK: Bills

    /// Logs one due date as spending. `rate` must be a real exchange rate, never a sample.
    @discardableResult
    func log(_ bill: RecurringBill, for occurrence: BillSchedule.Occurrence, rate: Decimal?, date: Date = .now) throws -> Transaction {
        guard let account = bill.payableAccount else { throw LedgerError.billNeedsAccount(name: bill.name) }
        guard let amount = bill.amountInBase(usdRate: rate) else { throw LedgerError.billNeedsRate(name: bill.name) }
        let row = try save(TransactionDraft(type: .recurringBill, amount: amount, date: date, account: account, bill: bill,
                                            billPeriodKey: occurrence.periodKey, fxRateUsed: bill.isInBaseCurrency ? nil : rate))
        advanceMarker(of: bill, through: max(occurrence.dueDate, date))
        try context.save()
        return row
    }

    /// Logs every due date of auto-log bills, dated when it fell due. Safe to call at any time:
    /// a period already logged is never logged again. Bills it can't log yet stay listed as due.
    func logAutomaticBills(rate: Decimal?, now: Date = .now) {
        let bills = (try? context.fetch(FetchDescriptor<RecurringBill>())) ?? []
        for bill in bills where bill.isActive && bill.autoLogExpense {
            for occurrence in bill.unpaidOccurrences(through: now) { _ = try? log(bill, for: occurrence, rate: rate, date: occurrence.dueDate) }
        }
    }

    /// Marks the oldest unpaid due date as dealt with, without logging anything.
    func skipNext(_ bill: RecurringBill, through end: Date) throws {
        guard let next = bill.unpaidOccurrences(through: end).first else { return }
        bill.lastLoggedPeriodKey = next.periodKey
        advanceMarker(of: bill, through: end)
        try context.save()
    }

    func save(_ draft: BillDraft, editing existing: RecurringBill? = nil, now: Date = .now) throws {
        guard !draft.name.trimmed.isEmpty else { throw LedgerError.nameRequired }
        guard draft.amount > 0 else { throw LedgerError.amountRequired }
        if let account = draft.fundingAccount { try requirePostable(account) }
        let bill: RecurringBill
        if let existing {
            bill = existing
            if draft.cycle != bill.billingCycle || draft.dueDay != bill.dueDay || draft.startDate != bill.startDate {
                bill.reschedule(cycle: draft.cycle, dueDay: draft.dueDay, startDate: draft.startDate)
            }
        } else {
            let last = try context.fetch(FetchDescriptor<RecurringBill>()).map(\.sortOrder).max() ?? -1
            bill = RecurringBill(name: "", category: draft.category, amount: draft.amount, billingCycle: draft.cycle, dueDay: draft.dueDay,
                                 startDate: draft.startDate, sortOrder: last + 1)
            context.insert(bill)
        }
        // Months spent paused aren't owed when a bill starts again.
        if draft.isActive, !bill.isActive {
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
            if let missed = bill.unpaidOccurrences(through: yesterday).last { bill.lastLoggedPeriodKey = missed.periodKey }
        }
        bill.name = draft.name.trimmed
        bill.category = draft.category
        bill.amount = draft.amount
        bill.currencyCode = draft.currencyCode
        bill.fundingAccount = draft.fundingAccount
        bill.autoLogExpense = draft.autoLogExpense
        bill.isActive = draft.isActive
        bill.logoAssetName = draft.logoAssetName
        bill.logoImageData = draft.logoImageData
        bill.fallbackSymbolName = draft.symbolName
        bill.notes = draft.notes.trimmed.isEmpty ? nil : draft.notes.trimmed
        try context.save()
    }

    /// Payments already logged stay in the ledger and keep the bill's name.
    func delete(_ bill: RecurringBill) throws {
        for row in bill.transactions where row.note.isEmpty { row.note = bill.name }
        context.delete(bill)
        try context.save()
    }

    /// Moves the marker over paid periods and stops at the first unpaid one, so paying January
    /// early never hides an unpaid December.
    private func advanceMarker(of bill: RecurringBill, through end: Date) {
        let paid = bill.paidPeriodKeys
        for occurrence in bill.schedule.unlogged(since: bill.lastLoggedPeriodKey, through: end) {
            guard paid.contains(occurrence.periodKey) else { return }
            bill.lastLoggedPeriodKey = occurrence.periodKey
        }
    }

    /// Deleting a payment makes its bill due again. Auto-log bills stay marked, or the row would
    /// come straight back.
    private func reopenBill(of row: Transaction) {
        guard row.type == .recurringBill, let bill = row.bill, !bill.autoLogExpense, let key = row.billPeriodKey,
              let marker = bill.lastLoggedPeriodKey, marker >= key else { return }
        let aYearOn = max(row.date, .now).addingTimeInterval(370 * 86_400)
        bill.lastLoggedPeriodKey = bill.schedule.occurrences(from: bill.startDate, through: aYearOn).last { $0.periodKey < key }?.periodKey
    }

    // MARK: Accounts and coins

    /// Adds an account, or a pocket when `parent` is given.
    @discardableResult
    func addAccount(name: String, kind: AccountKind, isSpendable: Bool = true, openingBalance: Decimal = 0,
                    parent: Account? = nil) throws -> Account {
        // Money already sitting in the parent would be stranded: containers can't be posted to.
        if let parent, parent.isPocket || (!parent.isContainer && (parent.hasActivity || parent.openingBalance != 0)) {
            throw LedgerError.cannotHoldPockets(name: parent.name)
        }
        let siblings = try context.fetch(FetchDescriptor<Account>()).filter { $0.parent?.id == parent?.id }
        let account = Account(name: name.trimmed, kind: parent?.kind ?? kind, isSpendable: isSpendable, openingBalance: openingBalance,
                              sortOrder: (siblings.map(\.sortOrder).max() ?? -1) + 1)
        context.insert(account)
        account.parent = parent
        try context.save()
        return account
    }

    func update(_ account: Account, name: String, kind: AccountKind, isSpendable: Bool) throws {
        account.name = name.trimmed
        account.kind = kind
        account.isSpendable = isSpendable
        try context.save()
    }

    func setArchived(_ archived: Bool, _ account: Account) throws {
        if archived, account.balance != 0 { throw LedgerError.accountNotEmpty(balance: account.balance) }
        account.isArchived = archived
        try context.save()
    }

    func delete(_ account: Account) throws {
        guard !account.hasActivity, !account.isContainer else { throw LedgerError.accountInUse }
        context.delete(account)
        try context.save()
    }

    @discardableResult
    func watch(coinID: String, symbol: String, name: String, assetClass: AssetClass = .crypto) throws -> AssetHolding {
        let all = try context.fetch(FetchDescriptor<AssetHolding>())
        if let existing = all.first(where: { $0.coinID == coinID }) { return existing }
        let holding = AssetHolding(coinID: coinID, symbol: symbol, name: name, assetClass: assetClass,
                                   sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1)
        context.insert(holding)
        try context.save()
        return holding
    }

    /// Moves a coin between the stablecoin and crypto buckets.
    func setClass(_ assetClass: AssetClass, of asset: AssetHolding) throws {
        asset.assetClass = assetClass
        try context.save()
    }

    func delete(_ asset: AssetHolding) throws {
        guard try trades(of: asset).isEmpty else { throw LedgerError.assetHasTrades(symbol: asset.symbol) }
        context.delete(asset)
        try context.save()
    }

    // MARK: Validation

    private func validate(_ draft: TransactionDraft) throws {
        // A zero-cost buy is allowed: airdrops, gifts, or coins with an unknown cost.
        guard draft.amount > 0 || (draft.type == .cryptoBuy && draft.amount == 0) else {
            throw LedgerError.amountRequired
        }
        for account in [draft.account, draft.destinationAccount].compactMap({ $0 }) { try requirePostable(account) }
        let fee = draft.feeAmount ?? 0
        guard fee >= 0 else { throw LedgerError.feeInvalid }

        switch draft.type {
        case .expense, .income, .fee, .recurringBill:
            guard draft.account != nil else { throw LedgerError.accountRequired }
            if draft.type == .income, fee >= draft.amount { throw LedgerError.feeInvalid }
        case .transfer:
            guard let from = draft.account, let to = draft.destinationAccount else { throw LedgerError.accountRequired }
            guard from.id != to.id else { throw LedgerError.sameAccount }
        case .cryptoBuy, .cryptoSell:
            guard draft.asset != nil else { throw LedgerError.assetRequired }
            guard let quantity = draft.assetQuantity, quantity > 0 else { throw LedgerError.quantityRequired }
            guard let rate = draft.fxRateUsed, rate > 0 else { throw LedgerError.rateRequired }
            if draft.feeCurrency == .token, fee >= quantity { throw LedgerError.feeInvalid }
            if draft.type == .cryptoSell {
                let feeInBase = draft.feeCurrency == .base ? fee : draft.feeCurrency == .usd ? fee * rate : 0
                if feeInBase >= draft.amount { throw LedgerError.feeInvalid }
            }
        case .adjustment:
            throw LedgerError.notEditable
        }
    }

    private func requirePostable(_ account: Account) throws {
        if account.isContainer { throw LedgerError.useAPocket(name: account.name) }
    }

    /// Checks the rows themselves, so a bill can't be logged twice even if its own marker is lost.
    private func ensureNotLogged(_ draft: TransactionDraft, excluding id: UUID?) throws {
        guard draft.type == .recurringBill, let bill = draft.bill, let key = draft.billPeriodKey else { return }
        let isLogged = try context.fetch(FetchDescriptor<Transaction>())
            .contains { $0.id != id && $0.bill?.id == bill.id && $0.billPeriodKey == key }
        if isLogged { throw LedgerError.billAlreadyLogged(name: bill.name) }
    }

    // MARK: Positions

    private func trades(of asset: AssetHolding) throws -> [Transaction] {
        let id = asset.id
        return try context.fetch(FetchDescriptor<Transaction>()).filter { $0.asset?.id == id && $0.type.isCrypto }
    }

    private func linkedRows(of transaction: Transaction) -> [Transaction] {
        guard let link = transaction.linkID else { return [transaction] }
        let rows = (try? context.fetch(FetchDescriptor<Transaction>()))?.filter { $0.linkID == link } ?? []
        return rows.isEmpty ? [transaction] : rows
    }

    private func position(of asset: AssetHolding, excluding ids: [UUID?] = [],
                          adding new: [HoldingMath.Trade] = []) throws -> HoldingMath.Position {
        let kept = try trades(of: asset).filter { !ids.contains($0.id) }.map(HoldingMath.Trade.init)
        do {
            return try HoldingMath.replay(kept + new)
        } catch let shortfall as HoldingMath.Shortfall {
            throw LedgerError.notEnoughCoins(symbol: asset.symbol, held: shortfall.held,
                                             needed: shortfall.needed, date: shortfall.date)
        }
    }

    private func apply(_ position: HoldingMath.Position, to asset: AssetHolding) {
        asset.quantity = position.quantity
        asset.averageBuyPriceUSD = position.averageBuyPriceUSD
        asset.realizedPnLUSD = position.realizedPnLUSD
        // Buying a watched coin makes it owned; selling the last of it returns it to the watchlist.
        asset.isWatchlistOnly = position.quantity == 0
    }
}

private extension HoldingMath.Trade {
    init(_ transaction: Transaction) {
        self.init(side: transaction.type == .cryptoBuy ? .buy : .sell,
                  quantity: transaction.assetQuantity ?? 0,
                  unitPriceUSD: transaction.unitPriceUSD ?? 0,
                  tokenFee: transaction.feeCurrency == .token ? transaction.feeAmount ?? 0 : 0,
                  date: transaction.date, createdAt: transaction.createdAt)
    }

    init(draft: TransactionDraft, createdAt: Date) {
        let quantity = draft.assetQuantity ?? 0
        let rate = draft.fxRateUsed ?? 0
        self.init(side: draft.type == .cryptoBuy ? .buy : .sell,
                  quantity: quantity,
                  unitPriceUSD: quantity > 0 && rate > 0 ? draft.amount / rate / quantity : 0,
                  tokenFee: draft.feeCurrency == .token ? draft.feeAmount ?? 0 : 0,
                  date: draft.date, createdAt: createdAt)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
