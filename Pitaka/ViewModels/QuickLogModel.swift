import Foundation
import Observation

/// The logging sheet: what the number pad types into, what is chosen, and what gets saved.
@MainActor
@Observable
final class QuickLogModel {
    enum Mode: String, CaseIterable, Identifiable {
        case expense = "Expense", income = "Income", transfer = "Transfer", crypto = "Crypto"
        var id: String { rawValue }
        static var available: [Mode] { AppDefaults.cryptoEnabled ? allCases : allCases.filter { $0 != .crypto } }
    }
    /// What the number pad is typing into.
    enum Field: Hashable {
        case amount, fee, quantity, rate

        var fractionDigits: Int {
            switch self {
            case .amount, .fee: 2
            case .quantity: 8
            case .rate: 4
            }
        }
    }
    enum Key: Hashable { case digit(Int), separator, delete }
    enum Fee: Hashable { case preset(Decimal), custom }

    private(set) var mode: Mode
    private(set) var field = Field.amount
    private var typed: [Field: String] = [:]
    /// A pre-filled rate is replaced by the first key, not added to.
    private var replacesNextKey = false

    private(set) var categoryID: String?
    private(set) var account: Account?
    var destination: Account?
    var asset: AssetHolding?
    var isSelling = false
    private(set) var fee = Fee.preset(0)
    var date = Date.now
    var note = ""
    var referenceNumber = ""
    var errorMessage: String?
    /// The receipt this entry was filled from. Text only.
    private(set) var receipt: ParsedReceipt?

    private var choseAccount = false
    private var accounts: [Account] = []
    /// Newest first.
    private var history: [Transaction] = []
    private var fx: FXQuote?
    private let locale: Locale

    init(mode: Mode = .expense, account: Account? = nil, locale: Locale = .current) {
        self.mode = mode
        self.account = account
        choseAccount = account != nil
        self.locale = locale
    }

    /// Fills in the defaults once the ledger is at hand.
    func prepare(accounts: [Account], history: [Transaction], assets: [AssetHolding], fx: FXQuote?) {
        self.accounts = accounts
        self.history = history.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
        self.fx = fx
        asset = self.history.lazy.compactMap(\.asset).first ?? assets.first
        if let rate = fx?.publishedRate { typed[.rate] = editable(rate) }
        applyDefaults()
    }

    // MARK: Choices

    func select(_ mode: Mode) {
        guard mode != self.mode else { return }
        self.mode = mode
        field = .amount
        categoryID = nil
        destination = nil
        // A receipt's fee was really paid, whether the entry is a transfer or an expense.
        setFee(takesFee ? receipt?.fee ?? 0 : 0)
        errorMessage = nil
        applyDefaults()
        applyReceiptAccounts()
    }

    /// Choosing a category also picks the account last used for it, unless one was chosen by hand.
    func select(categoryID: String) {
        self.categoryID = categoryID
        applyDefaults()
    }

    func select(account: Account?) {
        self.account = account
        choseAccount = true
        if destination?.id == account?.id { destination = nil }
    }

    func select(fee: Fee) {
        self.fee = fee
        if fee == .custom { focus(.fee) } else { typed[.fee] = nil; field = .amount }
    }

    func focus(_ field: Field) {
        self.field = field
        replacesNextKey = field == .rate
    }

    var categories: [Category] {
        switch mode {
        case .expense: AppDefaults.categories.filter { $0.kind == .expense }
        case .income: AppDefaults.categories.filter { $0.kind == .income }
        case .transfer, .crypto: []
        }
    }

    private func applyDefaults() {
        let type = transactionType
        if !choseAccount { account = AccountSuggestion.account(for: type, categoryID: categoryID, history: history, accounts: accounts) }
        if mode == .transfer, destination == nil { destination = lastDestination }
    }

    /// Where money from this account went last time.
    private var lastDestination: Account? {
        usable(history.first { $0.type == .transfer && $0.account?.id == account?.id }?.destinationAccount)
    }

    // MARK: Receipt

    /// Fills in whatever the receipt says and leaves the rest alone.
    func apply(_ receipt: ParsedReceipt) {
        guard let amount = receipt.amount else { return }
        removeReceipt()
        self.receipt = receipt
        errorMessage = nil
        mode = switch receipt.suggestedType {
        case "income": .income
        case "transfer" where receipt.cashIn != nil: .transfer
        // Otherwise only a transfer when it went to an account kept here. Money sent to someone else is spending.
        case "transfer" where account(of: receipt.destination) != nil: .transfer
        default: .expense
        }
        categoryID = nil
        destination = nil
        field = .amount
        typed[.amount] = editable(amount, cents: true)
        // The first key corrects a misread amount by replacing it.
        replacesNextKey = true
        setFee(takesFee ? receipt.fee ?? 0 : 0)
        referenceNumber = receipt.referenceNumber ?? ""
        if let date = receipt.transactionDate { self.date = date }
        if let name = receipt.recipientOrMerchant {
            if note.trimmed.isEmpty { note = name }
            // Paid them before? Then it's probably the same category.
            categoryID = history.first { $0.type == transactionType && $0.note.caseInsensitiveCompare(name) == .orderedSame }?.categoryID
        }
        applyReceiptAccounts()
    }

    /// Takes back what the receipt filled in.
    func removeReceipt() {
        guard let old = receipt else { return }
        receipt = nil
        typed[.amount] = nil
        replacesNextKey = false
        setFee(0)
        referenceNumber = ""
        if old.transactionDate != nil { date = .now }
        if note == old.recipientOrMerchant { note = "" }
        choseAccount = false
        destination = nil
        applyDefaults()
    }

    /// The receipt names a wallet or bank that isn't among the accounts, so none was chosen.
    var receiptAccountIsMissing: Bool {
        guard let provider = receipt?.provider, provider != .unknown else { return false }
        return account == nil && account(of: provider) == nil
    }

    /// An entry that already has this reference number.
    var loggedBefore: Transaction? {
        func plain(_ text: String) -> String { text.filter { $0.isLetter || $0.isNumber }.uppercased() }
        let reference = plain(referenceNumber)
        return reference.isEmpty ? nil : history.first { plain($0.referenceNumber) == reference }
    }

    private func applyReceiptAccounts() {
        guard let receipt, mode != .crypto else { return }
        if mode == .transfer, let cashIn = receipt.cashIn {
            choseAccount = true
            // Only a payment over the counter says where the money came from.
            account = cashIn == .overTheCounter ? accounts.postable.first { $0.kind == .cash } : nil
            // A text message may not name its wallet. The last place cash went is shown for checking.
            destination = account(of: receipt.destination) ?? (receipt.provider == .unknown && account != nil ? lastDestination : nil)
            return
        }
        guard receipt.provider != .unknown else { return }
        choseAccount = true
        if mode == .transfer {
            destination = account(of: receipt.destination)
            account = account(of: receipt.provider)
        } else {
            account = account(of: receipt.provider)
        }
    }

    /// Matched by account, institution or logo name. The pocket you spend from wins over savings.
    private func account(of provider: ParsedReceipt.Provider?) -> Account? {
        guard let provider, provider != .unknown else { return nil }
        let matches = accounts.postable.filter { account in
            [account.name, account.parent?.name, account.logoName, account.parent?.logoName].compactMap { $0 }.contains { provider.isNamed(in: $0) }
        }
        return matches.first(where: \.isSpendable) ?? matches.first
    }

    private func setFee(_ value: Decimal) {
        if AppDefaults.transferFeePresets.contains(value) || value == 0 {
            fee = .preset(value)
            typed[.fee] = nil
        } else {
            fee = .custom
            typed[.fee] = editable(value, cents: true)
        }
    }

    /// `cents` writes 245.50 rather than 245.5. Whole amounts stay whole.
    private func editable(_ value: Decimal, cents: Bool = false) -> String {
        let text = Format.editable(value).replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: separator)
        return cents && text.components(separatedBy: separator).last?.count == 1 && text.contains(separator) ? text + "0" : text
    }

    private func usable(_ account: Account?) -> Account? { accounts.postable.first { $0.id == account?.id } }

    private var transactionType: TransactionType {
        switch mode {
        case .expense: .expense
        case .income: .income
        case .transfer: .transfer
        case .crypto: isSelling ? .cryptoSell : .cryptoBuy
        }
    }

    // MARK: Number pad

    var separator: String { locale.decimalSeparator ?? "." }

    func press(_ key: Key) {
        errorMessage = nil
        var text = typed[field] ?? ""
        if replacesNextKey, key != .delete { text = "" }
        replacesNextKey = false
        switch key {
        case .delete: text = String(text.dropLast())
        case .separator: if !text.contains(separator) { text = (text.isEmpty ? "0" : text) + separator }
        case let .digit(digit):
            let parts = text.components(separatedBy: separator)
            if parts.count > 1 {
                guard parts[1].count < field.fractionDigits else { return }
            } else if text == "0" {
                text = ""
            } else if text.count >= 9 {
                return
            }
            text += String(digit)
        }
        typed[field] = text
    }

    func clear() { typed[field] = nil; replacesNextKey = false }

    func text(_ field: Field) -> String { typed[field] ?? "" }
    func display(_ field: Field) -> String { Format.typed(text(field), locale: locale) }
    func value(_ field: Field) -> Decimal { Format.parse(text(field), locale: locale) ?? 0 }

    // MARK: Saving

    var amount: Decimal { value(.amount) }
    var feeAmount: Decimal {
        guard takesFee else { return 0 }
        return if case let .preset(value) = fee { value } else { value(.fee) }
    }
    /// Everyday spending has no fee to fill in, unless a receipt shows one.
    var takesFee: Bool { mode == .transfer || mode == .crypto || (mode == .expense && (receipt?.fee ?? 0) > 0) }
    var hasInput: Bool { amount > 0 || value(.quantity) > 0 || !note.trimmed.isEmpty }

    /// What is still missing, for the button. Nil when ready to save.
    var missing: String? {
        if amount <= 0 { return "Enter an amount" }
        switch mode {
        case .expense, .income:
            if categoryID == nil { return "Choose a category" }
            if account == nil { return "Choose an account" }
        case .transfer:
            if account == nil || destination == nil { return "Choose both accounts" }
        case .crypto:
            if asset == nil { return "Choose a coin" }
            if value(.quantity) <= 0 { return "Enter how many coins" }
            if value(.rate) <= 0 { return "Enter the rate" }
        }
        return nil
    }

    /// True when this would take the account below zero. Allowed, because the ledger may be behind.
    var overdraws: Bool {
        guard let account, amount > 0, mode != .income, !(mode == .crypto && isSelling) else { return false }
        return account.balance < amount + feeAmount
    }

    func save(with ledger: LedgerService) -> Bool {
        guard missing == nil else { return false }
        do {
            if mode == .crypto, let asset {
                try ledger.save(TransactionDraft(type: transactionType, amount: amount, date: date, account: account, asset: asset,
                                                 assetQuantity: value(.quantity), feeAmount: feeAmount, fxRateUsed: value(.rate),
                                                 marketFXRate: fx?.publishedRate, note: note, referenceNumber: referenceNumber))
            } else {
                try ledger.save(TransactionDraft(type: transactionType, amount: amount, date: date, account: account, destinationAccount: destination,
                                                 categoryID: categoryID, feeAmount: feeAmount, note: note, referenceNumber: referenceNumber))
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
