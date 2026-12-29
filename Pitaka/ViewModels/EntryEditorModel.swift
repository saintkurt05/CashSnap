import Foundation
import Observation

/// Corrects one logged entry. Copies everything out of the row, so nothing changes until Save.
@MainActor
@Observable
final class EntryEditorModel {
    enum Kind { case everyday, trade, conversion, adjustment }

    /// What the form edits. Numbers stay as typed text until they are needed.
    struct Fields: Equatable {
        var type: TransactionType
        var amount = "", fee = "", quantity = "", toQuantity = "", rate = ""
        var feeCurrency = FeeCurrency.base
        var account: Account?
        var destination: Account?
        var categoryID: String?
        var asset: AssetHolding?
        var toAsset: AssetHolding?
        var date: Date
        var note: String
        var reference: String
    }

    let kind: Kind
    let title: String
    var fields: Fields
    var errorMessage: String?
    private let row: Transaction
    private let original: Fields
    /// Exact stored values. An untouched field keeps its own, however it was rounded for display.
    private let stored: [KeyPath<Fields, String>: Decimal]
    private let previousBalance: Decimal

    init(row: Transaction, ledger: LedgerService) {
        self.row = row
        title = row.title
        previousBalance = row.previousBalance ?? 0
        deletedAccount = row.account == nil ? row.accountLabel : nil
        deletedTo = row.destinationAccount == nil ? row.destinationLabel : nil
        var fields = Fields(type: row.type, date: row.date, note: row.note, reference: row.referenceNumber)
        var stored: [KeyPath<Fields, String>: Decimal] = [:]
        func fill(_ path: WritableKeyPath<Fields, String>, _ value: Decimal?) {
            guard let value else { return }
            stored[path] = value
            fields[keyPath: path] = Format.editable(value)
        }
        fields.account = row.account
        fields.destination = row.destinationAccount
        fields.categoryID = row.categoryID
        fields.asset = row.asset
        fields.feeCurrency = row.feeCurrency
        fill(\.fee, row.feeAmount)
        let halves = row.linkID == nil ? [] : ledger.linkedRows(of: row)
        if let sell = halves.first(where: { $0.type == .cryptoSell }), let buy = halves.first(where: { $0.type == .cryptoBuy }), let rate = sell.fxRateUsed, rate > 0 {
            kind = .conversion
            fields.asset = sell.asset
            fields.toAsset = buy.asset
            fields.feeCurrency = .token
            fill(\.fee, buy.feeAmount)
            fill(\.quantity, sell.assetQuantity)
            fill(\.toQuantity, buy.assetQuantity)
            fill(\.rate, rate)
            // In dollars here, unlike every other kind.
            fill(\.amount, sell.amount / rate)
        } else if row.type == .adjustment {
            kind = .adjustment
            fill(\.amount, row.reconciledBalance)
        } else {
            kind = row.type.isCrypto ? .trade : .everyday
            fill(\.amount, row.amount)
            fill(\.quantity, row.assetQuantity)
            fill(\.rate, row.fxRateUsed)
        }
        self.fields = fields
        self.stored = stored
        original = fields
    }

    /// The types this entry can be switched to. Bill payments and fees stay what they are.
    var types: [TransactionType] {
        // An IOU depends on it.
        if row.debtEntryID != nil { return [] }
        return switch original.type {
        case .expense, .income, .transfer: [.expense, .income, .transfer]
        case .cryptoBuy, .cryptoSell: kind == .trade ? [.cryptoBuy, .cryptoSell] : []
        case .fee, .recurringBill, .adjustment, .loanGiven, .loanRepayment, .borrowed, .debtPaid: []
        }
    }

    func select(_ type: TransactionType) {
        guard type != fields.type else { return }
        fields.type = type
        // Categories belong to a type, so coming back to the first one brings its category back.
        if kind == .everyday { fields.categoryID = type == original.type ? original.categoryID : nil }
    }

    var categories: [Category] {
        switch fields.type {
        case .expense: AppDefaults.categories.filter { $0.kind == .expense }
        case .income: AppDefaults.categories.filter { $0.kind == .income }
        default: []
        }
    }
    /// Income is logged after any fee, unless this one already had one.
    var takesFee: Bool { kind != .adjustment && (!isIncoming(fields.type) || (original.type == .income && !original.fee.isEmpty)) }

    private func isIncoming(_ type: TransactionType) -> Bool { [.income, .loanRepayment, .borrowed].contains(type) }

    /// What part of this entry belongs to an IOU, in words.
    var debtNote: String? {
        guard row.modelContext != nil, let portion = row.debtPortion else { return nil }
        return row.type == .expense ? "Others owe you \(Format.money(portion)) of this. Only the rest counts as spending."
            : "\(Format.money(portion)) of this paid you back. Only the rest counts as income."
    }

    /// Nil when it can't be read. An empty fee is zero.
    func value(_ path: KeyPath<Fields, String>) -> Decimal? { value(path, in: fields) }
    private func value(_ path: KeyPath<Fields, String>, in fields: Fields) -> Decimal? {
        let text = fields[keyPath: path]
        if text == original[keyPath: path], let exact = stored[path] { return exact }
        return path == \.fee && text.trimmed.isEmpty ? 0 : Format.parse(text)
    }

    /// "Deleted (Maya)", when that is where the money was. The entry can stay there or move to another account.
    let deletedAccount: String?
    private let deletedTo: String?
    var deletedDestination: String? { original.type == .transfer ? deletedTo : nil }

    var hasChanges: Bool { fields != original }

    var canSave: Bool {
        guard hasChanges, let amount = value(\.amount), let fee = takesFee ? value(\.fee) : 0, fee >= 0 else { return false }
        switch kind {
        case .adjustment: return true
        case .everyday:
            let isSameType = fields.type == original.type
            guard amount > 0, fields.account != nil || (isSameType && deletedAccount != nil) else { return false }
            if fields.type == .transfer {
                guard fields.destination != nil || (isSameType && deletedDestination != nil) else { return false }
                return fields.account == nil || fields.destination != fields.account
            }
            return fields.categoryID != nil || fields.type == original.type
        case .trade:
            // Zero is a real cost for a buy: airdrops and gifts.
            return (amount > 0 || (amount == 0 && fields.type == .cryptoBuy)) && isPositive(\.quantity) && isPositive(\.rate) && fields.asset != nil
        case .conversion:
            return amount > 0 && isPositive(\.quantity) && isPositive(\.toQuantity) && isPositive(\.rate)
                && fields.asset != nil && fields.toAsset != nil && fields.asset != fields.toAsset
        }
    }
    private func isPositive(_ path: KeyPath<Fields, String>) -> Bool { (value(path) ?? 0) > 0 }

    /// Accounts whose balance this edit moves, with what each will show.
    var projectedBalances: [(account: Account, balance: Decimal)] {
        guard hasChanges, kind != .conversion else { return [] }
        var seen: [Account] = []
        for account in [original.account, original.destination, fields.account, fields.destination].compactMap({ $0 }) where !seen.contains(account) { seen.append(account) }
        return seen.compactMap { account in
            guard let before = effect(of: original, on: account), let after = effect(of: fields, on: account), before != after else { return nil }
            return (account, account.balance - before + after)
        }
    }

    private func effect(of fields: Fields, on account: Account) -> Decimal? {
        guard let amount = value(\.amount, in: fields) else { return nil }
        if kind == .adjustment { return fields.account == account ? amount - previousBalance : 0 }
        guard let typedFee = takesFee ? value(\.fee, in: fields) : 0 else { return nil }
        let fee: Decimal
        switch fields.feeCurrency {
        case .base: fee = typedFee
        case .usd: fee = typedFee * (value(\.rate, in: fields) ?? 0)
        case .token: fee = 0
        }
        let isIncoming = isIncoming(fields.type) || fields.type == .cryptoSell
        var total: Decimal = 0
        if fields.account == account { total += isIncoming ? amount - fee : -(amount + fee) }
        if fields.type == .transfer, fields.destination == account { total += amount }
        return total
    }

    func save(with ledger: LedgerService) -> Bool {
        guard canSave, let amount = value(\.amount) else { return false }
        // Undo on a notification can remove the entry while this is open.
        guard row.modelContext != nil else {
            errorMessage = "This entry was deleted, so there’s nothing to change. Log it again if you need it."
            return false
        }
        let fee = takesFee ? value(\.fee) : nil
        do {
            switch kind {
            case .adjustment:
                try ledger.correct(row, actualBalance: amount, date: fields.date, note: fields.note, reference: fields.reference)
            case .conversion:
                guard let from = fields.asset, let to = fields.toAsset, let quantity = value(\.quantity), let received = value(\.toQuantity), let rate = value(\.rate) else { return false }
                try ledger.convert(ConversionDraft(from: from, fromQuantity: quantity, to: to, toQuantity: received, valueUSD: amount, fxRate: rate,
                                                   feeAmount: fee, date: fields.date, note: fields.note, tags: row.tags, referenceNumber: fields.reference), editing: row)
            case .everyday, .trade:
                try ledger.save(TransactionDraft(type: fields.type, amount: amount, date: fields.date, account: fields.account, destinationAccount: fields.destination,
                                                 categoryID: fields.type == .transfer ? nil : fields.categoryID, bill: row.bill, billPeriodKey: row.billPeriodKey,
                                                 asset: fields.asset, assetQuantity: value(\.quantity), feeAmount: fee, feeCurrency: fields.feeCurrency,
                                                 fxRateUsed: value(\.rate), marketFXRate: row.marketFXRate, note: fields.note, tags: row.tags,
                                                 referenceNumber: fields.reference), editing: row)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func delete(with ledger: LedgerService) -> Bool {
        guard row.modelContext != nil else { return true }
        do { try ledger.delete(row); return true } catch { errorMessage = error.localizedDescription; return false }
    }
}
