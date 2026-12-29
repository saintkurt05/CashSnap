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
    case correctionIsZero
    case notEditable
    case useAPocket(name: String)
    case cannotHoldPockets(name: String)
    case billAlreadyLogged(name: String)
    case billNeedsAccount(name: String)
    case billNeedsRate(name: String)
    case assetHasTrades(symbol: String)
    case nothingOwed
    case tooMuchPaid(remaining: Decimal)
    case belowPaid(Decimal)
    case belowDebtPortion(Decimal)
    case sharesTooLarge(total: Decimal)
    case debtHasPayments
    case changedMeanwhile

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
        case .correctionIsZero: "That’s the balance CashSnap already had, so nothing needed adjusting. Delete this entry instead."
        case .notEditable: "This entry can’t be changed that way. Delete it and log it again."
        case let .useAPocket(name): "Choose a pocket inside \(name)."
        case let .cannotHoldPockets(name): "\(name) can’t hold pockets because it already has its own money or is a pocket itself."
        case let .billAlreadyLogged(name): "\(name) is already logged for this period."
        case let .billNeedsAccount(name): "Choose the account that pays for \(name) first."
        case let .billNeedsRate(name): "\(name) is billed in dollars, and there’s no live exchange rate yet. Go online and pull down to update, then try again."
        case .nothingOwed: "This is already settled, so there’s nothing left to pay."
        case let .tooMuchPaid(remaining): "Only \(Format.money(remaining)) is left on this. Enter that or less."
        case let .belowPaid(paid): "\(Format.money(paid)) of this was already paid back, so the amount can’t be lower."
        case let .belowDebtPortion(portion): "\(Format.money(portion)) of this belongs to an IOU, so the amount can’t be lower."
        case let .sharesTooLarge(total): "The shares add up to more than the \(Format.money(total)) bill."
        case .debtHasPayments: "Some of this was already paid back. Remove those payments first, under Owed to me in Accounts."
        case .changedMeanwhile: "Something chosen here was removed by a sync in the meantime. Close this, then start again."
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
    /// The paused purchase this expense buys. Nil in an edit keeps what the row has.
    var coolOffItemID: UUID?
}

/// Everything the account editor can change.
struct AccountDraft: Equatable {
    var name = ""
    var kind = AccountKind.bank
    var logoName: String?
    var cardStyle = CardStyle.slate
    var isSpendable = true
    /// Only for a new account. After that, `reconcile` corrects a balance.
    var openingBalance: Decimal = 0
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
        // Money lent or paid back always has an IOU behind it, so it starts in `DebtLedgerService`.
        if draft.type.isDebt, existing?.debtEntryID == nil { throw LedgerError.notEditable }
        try validate(draft, editing: existing)
        if let existing { try debts.checkEdit(of: existing, to: draft) }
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
        do {
            try debts.follow(transaction)
            try settleCoolOff(transaction)
        } catch { context.rollback(); throw error }
        try saveOrRollBack()
        return transaction
    }

    private var debts: DebtLedgerService { DebtLedgerService(context: context) }

    /// One row without saving, for `DebtLedgerService`, which saves it together with its IOU.
    func write(_ draft: TransactionDraft, to existing: Transaction? = nil, debtEntryID: UUID? = nil) throws -> Transaction {
        guard !draft.type.isCrypto else { throw LedgerError.notEditable }
        try validate(draft, editing: existing)
        let row = existing ?? Transaction(type: draft.type, amount: draft.amount)
        if existing == nil { context.insert(row) }
        fill(row, from: draft)
        row.debtEntryID = debtEntryID
        try settleCoolOff(row)
        return row
    }

    /// Keeps a paused purchase in step with the expense that bought it. The caller saves.
    private func settleCoolOff(_ row: Transaction) throws {
        guard let id = row.coolOffItemID else { return }
        let item = try context.fetch(FetchDescriptor<CoolOffItem>(predicate: #Predicate { $0.id == id })).first
        if let item, row.type.isSpending {
            // Correcting the expense later doesn't change when it was decided. A second expense for it leaves the first linked.
            if item.status != .bought { item.markBought(by: row.id) }
        } else {
            // Not spending after all, or a sync removed the item in the meantime.
            row.coolOffItemID = nil
            try reopenCoolOff(row)
        }
    }

    /// Undecided again, once the expense that bought it is gone. The caller saves. Two devices can each have logged one: then the other still buys it.
    func reopenCoolOff(_ row: Transaction) throws {
        let id = row.id
        for item in try context.fetch(FetchDescriptor<CoolOffItem>(predicate: #Predicate { $0.linkedTransactionID == id })) {
            let itemID: UUID? = item.id
            let others = try context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.coolOffItemID == itemID && $0.id != id }, sortBy: [SortDescriptor(\.createdAt)]))
            if let other = others.first(where: \.type.isSpending) { item.markBought(by: other.id, at: item.decidedAt ?? other.createdAt) } else { item.reopen() }
        }
    }

    /// Unsaved changes could otherwise still be written later, after the person was told it failed.
    private func saveOrRollBack() throws {
        do { try context.commit() } catch {
            context.rollback()
            throw error
        }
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
        try saveOrRollBack()
    }

    private func fill(_ transaction: Transaction, from draft: TransactionDraft) {
        transaction.type = draft.type
        transaction.amount = draft.amount
        transaction.date = draft.date
        transaction.account = draft.account
        transaction.destinationAccount = draft.type == .transfer ? draft.destinationAccount : nil
        // Another account takes the place of a deleted one.
        if draft.account != nil { transaction.accountNameSnapshot = nil }
        if draft.type != .transfer || draft.destinationAccount != nil { transaction.destinationNameSnapshot = nil }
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
        if let id = draft.coolOffItemID { transaction.coolOffItemID = id }
    }

    /// Writes both halves in one save. `existing` is either half of the conversion being corrected.
    func convert(_ draft: ConversionDraft, editing existing: Transaction? = nil) throws {
        let old = existing.map(linkedRows) ?? []
        let oldSell = old.first { $0.type == .cryptoSell }, oldBuy = old.first { $0.type == .cryptoBuy }
        guard existing == nil || (old.count == 2 && oldSell != nil && oldBuy != nil) else { throw LedgerError.notEditable }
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
        let sellCreated = oldSell?.createdAt ?? .now, buyCreated = oldBuy?.createdAt ?? .now
        let replaced = old.map { Optional($0.id) }
        var positions = [(draft.from, try position(of: draft.from, excluding: replaced, adding: [.init(draft: sell, createdAt: sellCreated)])),
                         (draft.to, try position(of: draft.to, excluding: replaced, adding: [.init(draft: buy, createdAt: buyCreated)]))]
        for asset in old.compactMap(\.asset) where asset.id != draft.from.id && asset.id != draft.to.id {
            positions.append((asset, try position(of: asset, excluding: replaced)))
        }

        let link = existing?.linkID ?? UUID()
        for (row, leg, createdAt) in [(oldSell, sell, sellCreated), (oldBuy, buy, buyCreated)] {
            let transaction = row ?? Transaction(type: leg.type, amount: leg.amount)
            if row == nil { context.insert(transaction) }
            fill(transaction, from: leg)
            transaction.createdAt = createdAt
            transaction.linkID = link
        }
        positions.forEach { apply($0.1, to: $0.0) }
        try saveOrRollBack()
    }

    /// Records the gap between the ledger and the balance shown in the real app or wallet.
    @discardableResult
    func reconcile(_ account: Account, actualBalance: Decimal, note: String = "", date: Date = .now) throws -> Transaction {
        try requirePresent([account])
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
        try context.commit()
        return transaction
    }

    /// Fixes a mistyped reconcile. The balance CashSnap had back then stays, so only the gap changes.
    func correct(_ row: Transaction, actualBalance: Decimal, date: Date, note: String, reference: String) throws {
        guard row.type == .adjustment, let before = row.previousBalance else { throw LedgerError.notEditable }
        guard actualBalance != before else { throw LedgerError.correctionIsZero }
        row.amount = actualBalance - before
        row.reconciledBalance = actualBalance
        row.date = date
        row.note = note.trimmed
        row.referenceNumber = reference.trimmed
        try saveOrRollBack()
    }

    /// Deletes a row, and the other half if it is part of a conversion.
    func delete(_ transaction: Transaction) throws {
        let rows = linkedRows(of: transaction)
        let removed = rows.map { Optional($0.id) }
        var assets: [AssetHolding] = []
        for asset in rows.compactMap(\.asset) where !assets.contains(where: { $0.id == asset.id }) { assets.append(asset) }
        let positions = try assets.map { ($0, try position(of: $0, excluding: removed)) }
        try rows.forEach(debts.release)
        try rows.forEach(reopenCoolOff)
        rows.forEach(reopenBill)
        rows.forEach(context.delete)
        positions.forEach { apply($0.1, to: $0.0) }
        try saveOrRollBack()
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
        try context.commit()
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
        try context.commit()
    }

    func save(_ draft: BillDraft, editing existing: RecurringBill? = nil, now: Date = .now) throws {
        guard !draft.name.trimmed.isEmpty else { throw LedgerError.nameRequired }
        guard draft.amount > 0 else { throw LedgerError.amountRequired }
        try requirePresent([existing, draft.fundingAccount])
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
        try context.commit()
    }

    /// Payments already logged stay in the ledger and keep the bill's name.
    func delete(_ bill: RecurringBill) throws {
        for row in bill.transactions where row.note.isEmpty { row.note = bill.name }
        context.delete(bill)
        try context.commit()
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
        let account = try insertAccount(name: name, kind: parent?.kind ?? kind, isSpendable: isSpendable, openingBalance: openingBalance, parent: parent)
        try context.commit()
        return account
    }

    /// Last in the stack, or among its pockets. The caller saves.
    private func insertAccount(name: String, kind: AccountKind, isSpendable: Bool, openingBalance: Decimal, parent: Account? = nil) throws -> Account {
        let siblings = try context.fetch(FetchDescriptor<Account>()).filter { $0.parent?.id == parent?.id }
        let account = Account(name: name.trimmed, kind: kind, isSpendable: isSpendable, openingBalance: openingBalance,
                              sortOrder: (siblings.map(\.sortOrder).max() ?? -1) + 1)
        context.insert(account)
        account.parent = parent
        return account
    }

    /// Adds an account, or changes how one looks and counts. Its balance only changes through the ledger.
    @discardableResult
    func save(_ draft: AccountDraft, editing existing: Account? = nil) throws -> Account {
        guard !draft.name.trimmed.isEmpty else { throw LedgerError.nameRequired }
        try requirePresent([existing])
        return try context.inOneSave {
            let account = try existing ?? insertAccount(name: draft.name, kind: draft.kind, isSpendable: draft.isSpendable, openingBalance: draft.openingBalance)
            account.name = draft.name.trimmed
            account.logoName = draft.logoName
            account.cardStyle = draft.cardStyle
            if !account.isContainer { account.isSpendable = draft.isSpendable }
            // A pocket is always the same kind as its institution.
            if !account.isPocket { for one in [account] + account.pockets { one.kind = draft.kind } }
            return account
        }
    }

    /// Whether this money counts in Safe to spend. Balances don't change.
    func setSpendable(_ isSpendable: Bool, _ account: Account) throws {
        try requirePostable(account)
        account.isSpendable = isSpendable
        try saveOrRollBack()
    }

    /// Saves the card stack's order, back to front. Accounts left out, such as archived ones, follow in their old order.
    func setCardOrder(_ ids: [UUID]) throws {
        let accounts = try context.fetch(FetchDescriptor<Account>()).filter { !$0.isPocket }
        func place(_ account: Account) -> Int { ids.firstIndex(of: account.id) ?? ids.count + account.sortOrder }
        for (index, account) in accounts.sorted(by: { (place($0), $0.name) < (place($1), $1.name) }).enumerated() where account.sortOrder != index {
            account.sortOrder = index
        }
        try saveOrRollBack()
    }

    @discardableResult
    func watch(coinID: String, symbol: String, name: String, assetClass: AssetClass = .crypto) throws -> AssetHolding {
        let all = try context.fetch(FetchDescriptor<AssetHolding>())
        if let existing = all.first(where: { $0.coinID == coinID }) { return existing }
        let holding = AssetHolding(coinID: coinID, symbol: symbol, name: name, assetClass: assetClass,
                                   sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1)
        context.insert(holding)
        try context.commit()
        return holding
    }

    /// Moves a coin between the stablecoin and crypto buckets.
    func setClass(_ assetClass: AssetClass, of asset: AssetHolding) throws {
        asset.assetClass = assetClass
        try context.commit()
    }

    func delete(_ asset: AssetHolding) throws {
        guard try trades(of: asset).isEmpty else { throw LedgerError.assetHasTrades(symbol: asset.symbol) }
        context.delete(asset)
        try context.commit()
    }

    // MARK: Validation

    /// A sync can remove something while a form that uses it is open.
    private func requirePresent(_ models: [(any PersistentModel)?]) throws {
        if models.contains(where: { $0.map { $0.modelContext == nil } ?? false }) { throw LedgerError.changedMeanwhile }
    }

    /// An entry whose account was deleted can still be corrected without choosing another one.
    private func validate(_ draft: TransactionDraft, editing existing: Transaction? = nil) throws {
        let isSameType = existing?.type == draft.type
        let hasSource = draft.account != nil || (isSameType && existing?.accountNameSnapshot != nil)
        let hasDestination = draft.destinationAccount != nil || (isSameType && existing?.destinationNameSnapshot != nil)
        try requirePresent([draft.account, draft.destinationAccount, draft.asset, draft.bill])
        // A zero-cost buy is allowed: airdrops, gifts, or coins with an unknown cost.
        guard draft.amount > 0 || (draft.type == .cryptoBuy && draft.amount == 0) else {
            throw LedgerError.amountRequired
        }
        for account in [draft.account, draft.destinationAccount].compactMap({ $0 }) { try requirePostable(account) }
        let fee = draft.feeAmount ?? 0
        guard fee >= 0 else { throw LedgerError.feeInvalid }

        switch draft.type {
        case .expense, .income, .fee, .recurringBill, .loanGiven, .loanRepayment, .borrowed, .debtPaid:
            guard hasSource else { throw LedgerError.accountRequired }
            if [.income, .loanRepayment, .borrowed].contains(draft.type), fee >= draft.amount { throw LedgerError.feeInvalid }
        case .transfer:
            guard hasSource, hasDestination else { throw LedgerError.accountRequired }
            guard draft.account == nil || draft.account?.id != draft.destinationAccount?.id else { throw LedgerError.sameAccount }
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

    /// A row, or both halves of a conversion.
    func linkedRows(of transaction: Transaction) -> [Transaction] {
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
