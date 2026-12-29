import Foundation
import SwiftData

/// One ledger row, in the base currency. `amount` is positive for every type except `.adjustment`, which is signed.
@Model
final class Transaction {
    @Attribute(.unique) var id: UUID
    private(set) var typeRaw: String
    var date: Date
    var createdAt: Date
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""
    var note: String
    var tags: [String]
    var referenceNumber: String
    /// An `AppDefaults.categories` id.
    var categoryID: String?
    /// The bill period this row paid, e.g. "2026-12". A second guard against duplicates.
    var billPeriodKey: String?
    /// Shared by the two halves of a coin-to-coin conversion.
    var linkID: UUID?
    /// The `DebtEntry` this row belongs to, or the first of several.
    var debtEntryID: UUID?
    /// The `CoolOffItem` this expense bought.
    var coolOffItemID: UUID? = nil
    /// Names of accounts this row belonged to that were deleted since.
    var accountNameSnapshot: String? = nil
    var destinationNameSnapshot: String? = nil

    private(set) var amountRaw: String
    private(set) var feeAmountRaw: String?
    private(set) var feeCurrencyRaw: String
    private(set) var assetQuantityRaw: String?
    private(set) var fxRateUsedRaw: String?
    private(set) var marketFXRateRaw: String?
    private(set) var previousBalanceRaw: String?
    private(set) var reconciledBalanceRaw: String?
    private(set) var debtPortionRaw: String?

    var account: Account?
    var destinationAccount: Account?
    var bill: RecurringBill?
    var asset: AssetHolding?

    init(type: TransactionType, amount: Decimal, date: Date = .now) {
        id = UUID()
        typeRaw = type.rawValue
        self.date = date
        createdAt = .now
        note = ""
        tags = []
        referenceNumber = ""
        amountRaw = DecimalStorage.encode(amount)
        feeCurrencyRaw = FeeCurrency.base.rawValue
    }

    var type: TransactionType {
        get { TransactionType(rawValue: typeRaw) ?? .expense }
        set { typeRaw = newValue.rawValue }
    }
    var amount: Decimal {
        get { DecimalStorage.decode(amountRaw) }
        set { amountRaw = DecimalStorage.encode(newValue) }
    }
    var feeAmount: Decimal? {
        get { DecimalStorage.decode(feeAmountRaw) }
        set { feeAmountRaw = DecimalStorage.encode(newValue) }
    }
    var feeCurrency: FeeCurrency {
        get { FeeCurrency(rawValue: feeCurrencyRaw) ?? .base }
        set { feeCurrencyRaw = newValue.rawValue }
    }
    var assetQuantity: Decimal? {
        get { DecimalStorage.decode(assetQuantityRaw) }
        set { assetQuantityRaw = DecimalStorage.encode(newValue) }
    }
    /// Base currency per dollar actually paid or received, e.g. the P2P rate. Also set on dollar bills.
    var fxRateUsed: Decimal? {
        get { DecimalStorage.decode(fxRateUsedRaw) }
        set { fxRateUsedRaw = DecimalStorage.encode(newValue) }
    }
    /// Market rate when the trade was logged, kept to measure FX leakage.
    var marketFXRate: Decimal? {
        get { DecimalStorage.decode(marketFXRateRaw) }
        set { marketFXRateRaw = DecimalStorage.encode(newValue) }
    }
    var previousBalance: Decimal? {
        get { DecimalStorage.decode(previousBalanceRaw) }
        set { previousBalanceRaw = DecimalStorage.encode(newValue) }
    }
    var reconciledBalance: Decimal? {
        get { DecimalStorage.decode(reconciledBalanceRaw) }
        set { reconciledBalanceRaw = DecimalStorage.encode(newValue) }
    }
    /// The part of an expense others owe you, or of an income that repaid you. Never spending or income.
    var debtPortion: Decimal? {
        get { DecimalStorage.decode(debtPortionRaw) }
        set { debtPortionRaw = DecimalStorage.encode(newValue) }
    }

    // MARK: Derived

    /// The account's name, or "Deleted (Maya)" once it is gone. Nil for a row that never had one.
    var accountLabel: String? { account?.name ?? accountNameSnapshot.map { "Deleted (\($0))" } }
    var destinationLabel: String? { destinationAccount?.name ?? destinationNameSnapshot.map { "Deleted (\($0))" } }

    /// What counts as spending or income: your own share.
    var ownAmount: Decimal { amount - (debtPortion ?? 0) }

    /// Coin price implied by what was paid: amount / rate / quantity.
    var unitPriceUSD: Decimal? {
        guard let assetQuantity, assetQuantity > 0, let fxRateUsed, fxRateUsed > 0 else { return nil }
        return amount / fxRateUsed / assetQuantity
    }

    /// The fee in the base currency, whichever currency it was charged in.
    var feeInBase: Decimal {
        guard let feeAmount else { return 0 }
        switch feeCurrency {
        case .base: return feeAmount
        case .usd: return feeAmount * (fxRateUsed ?? 0)
        case .token:
            guard let assetQuantity, assetQuantity > 0 else { return 0 }
            return feeAmount * amount / assetQuantity
        }
    }

    /// Token fees come out of the coins, so they never touch the account.
    private var feeChargedToAccount: Decimal { feeCurrency == .token ? 0 : feeInBase }

    /// Effect on `account`. The receiving side of a transfer is handled by `destinationAccount`.
    var sourceAccountDelta: Decimal {
        switch type {
        case .expense, .transfer, .fee, .recurringBill, .cryptoBuy, .loanGiven, .debtPaid: -(amount + feeChargedToAccount)
        case .income, .cryptoSell, .loanRepayment, .borrowed: amount - feeChargedToAccount
        case .adjustment: amount
        }
    }

    /// Base currency lost to a worse-than-market rate. Negative means the rate was better than market.
    var fxLeakage: Decimal {
        guard type.isCrypto, linkID == nil,
              let used = fxRateUsed, used > 0, let market = marketFXRate, market > 0 else { return 0 }
        let usd = amount / used
        return type == .cryptoBuy ? usd * (used - market) : usd * (market - used)
    }

    var title: String {
        switch type {
        case .expense, .income, .fee:
            if !note.isEmpty { return note }
            return Category.find(categoryID)?.name ?? type.title
        case .recurringBill: return bill?.name ?? (note.isEmpty ? type.title : note)
        case .transfer: return "\(accountLabel ?? "Account") to \(destinationLabel ?? "account")"
        case .cryptoBuy: return "\(linkID == nil ? "Bought" : "Converted to") \(asset?.symbol ?? "crypto")"
        case .cryptoSell: return "\(linkID == nil ? "Sold" : "Converted from") \(asset?.symbol ?? "crypto")"
        // The note names the person, as in "Juan, Samgyup split".
        case .loanGiven: return note.isEmpty ? type.title : "Lent to \(note)"
        case .loanRepayment: return note.isEmpty ? type.title : "Paid back by \(note)"
        case .borrowed: return note.isEmpty ? type.title : "Borrowed from \(note)"
        case .debtPaid: return note.isEmpty ? type.title : "Paid back to \(note)"
        case .adjustment: return "\(accountLabel ?? "Account") reconciled"
        }
    }
}
