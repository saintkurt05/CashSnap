import Foundation
import SwiftData

/// A subscription or fixed expense. `BillSchedule` turns it into due dates.
@Model
final class RecurringBill {
    @Attribute(.unique) var id: UUID
    var name: String
    private(set) var categoryRaw: String
    private(set) var amountRaw: String
    /// The base currency or USD.
    var currencyCode: String
    private(set) var billingCycleRaw: String
    /// 1 to 31. Short months use their last day. Weekly bills ignore it and repeat on the
    /// weekday of `startDate`.
    private(set) var dueDay: Int
    /// Nothing is due before this date. Also supplies the month of a yearly bill.
    private(set) var startDate: Date
    /// Creates the expense by itself on the due date instead of asking.
    var autoLogExpense: Bool
    var isActive: Bool
    var notes: String?
    /// The latest period already logged, e.g. "2026-12". Prevents duplicates.
    var lastLoggedPeriodKey: String?
    var sortOrder: Int
    var createdAt: Date
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""
    /// When `lastLoggedPeriodKey` moved. Apart from `updatedAt`, because paying a bill on one device must not undo a rename on the other.
    var periodUpdatedAt: Date?
    /// An image in Assets.xcassets. Ignored when it isn't there.
    var logoAssetName: String? = nil
    /// SF Symbol shown without a logo. "repeat" means nothing was chosen, so the bill's category decides.
    var fallbackSymbolName: String = "repeat"
    /// A logo picked from Photos, already scaled down. Wins over `logoAssetName`.
    @Attribute(.externalStorage) var logoImageData: Data? = nil

    var fundingAccount: Account?
    @Relationship(deleteRule: .nullify, inverse: \Transaction.bill)
    var transactions: [Transaction] = []

    init(name: String, category: BillCategory, amount: Decimal, currencyCode: String = AppDefaults.baseCurrencyCode,
         billingCycle: BillingCycle = .monthly, dueDay: Int, startDate: Date = .now, autoLogExpense: Bool = false,
         notes: String? = nil, sortOrder: Int = 0) {
        id = UUID()
        self.name = name
        categoryRaw = category.rawValue
        amountRaw = DecimalStorage.encode(amount)
        self.currencyCode = currencyCode
        billingCycleRaw = billingCycle.rawValue
        self.dueDay = min(max(dueDay, 1), 31)
        self.startDate = startDate
        self.autoLogExpense = autoLogExpense
        isActive = true
        self.notes = notes
        self.sortOrder = sortOrder
        createdAt = .now
    }

    var category: BillCategory {
        get { BillCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }
    var amount: Decimal {
        get { DecimalStorage.decode(amountRaw) }
        set { amountRaw = DecimalStorage.encode(newValue) }
    }
    var billingCycle: BillingCycle { BillingCycle(rawValue: billingCycleRaw) ?? .monthly }

    /// Changes when the bill falls due. Period keys differ between cycles, so a new cycle starts
    /// fresh from `startDate`; moving the day within the same cycle keeps the logged period.
    func reschedule(cycle: BillingCycle, dueDay: Int, startDate: Date) {
        if cycle != billingCycle { lastLoggedPeriodKey = nil }
        billingCycleRaw = cycle.rawValue
        self.dueDay = min(max(dueDay, 1), 31)
        self.startDate = startDate
    }

    /// Amount in the base currency, or nil while a dollar bill has no exchange rate.
    func amountInBase(usdRate: Decimal?) -> Decimal? {
        isInBaseCurrency ? amount : usdRate.map { amount * $0 }
    }
    var isInBaseCurrency: Bool { currencyCode == AppDefaults.baseCurrencyCode }

    /// The funding account, if it can still be posted to.
    var payableAccount: Account? {
        fundingAccount.flatMap { $0.isContainer || $0.isArchived || $0.parent?.isArchived == true ? nil : $0 }
    }
    var badge: BillBadge {
        BillBadge(name: name, logoAssetName: logoAssetName, logoImageData: logoImageData, chosenSymbolName: fallbackSymbolName, category: category)
    }
    var paidPeriodKeys: Set<String> { Set(transactions.compactMap(\.billPeriodKey)) }
}

/// Everything needed to draw a bill's logo, as plain values.
struct BillBadge: Equatable, Sendable {
    static let automaticSymbol = "repeat"

    var name: String
    var logoAssetName: String?
    var logoImageData: Data?
    var chosenSymbolName = automaticSymbol
    var category: BillCategory

    /// The symbol to draw, or nil to draw `monogram`. Subscriptions are known by name, essentials by kind.
    var symbolName: String? {
        if chosenSymbolName != Self.automaticSymbol { return chosenSymbolName }
        return category == .subscription && !monogram.isEmpty ? nil : category.symbolName
    }
    /// First letters of the first two words.
    var monogram: String { name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap { $0.first(where: \.isLetter) }.map { String($0).uppercased() }.joined() }
}
