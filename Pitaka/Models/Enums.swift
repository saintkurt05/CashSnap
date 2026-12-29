import Foundation

// Raw values are stored in the database. Adding a case is safe and needs no migration.
// Never rename or reuse a raw value.

enum AccountKind: String, CaseIterable, Identifiable, Sendable {
    case cash, bank, eWallet

    var id: String { rawValue }
    var title: String {
        switch self {
        case .cash: "Cash"
        case .bank: "Bank"
        case .eWallet: "E-wallet"
        }
    }
    var symbolName: String {
        switch self {
        case .cash: "banknote"
        case .bank: "building.columns"
        case .eWallet: "iphone"
        }
    }
}

/// Card surfaces. Colors live in `AccountCardTheme`.
enum CardStyle: String, CaseIterable, Identifiable, Sendable {
    case paper, obsidian, ocean, forest, violet, slate
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum AssetClass: String, CaseIterable, Identifiable, Sendable {
    /// Dollar hedge, such as USDT or USDC.
    case stablecoin
    /// Volatile coins, such as BTC.
    case crypto

    var id: String { rawValue }
    var title: String { self == .stablecoin ? "Stablecoins" : "Crypto" }
}

enum TransactionType: String, CaseIterable, Identifiable, Sendable {
    case expense, income, transfer, fee, recurringBill, cryptoBuy, cryptoSell, adjustment
    /// Lending and getting it back, then borrowing and paying it back. Never spending or income.
    case loanGiven, loanRepayment, borrowed, debtPaid

    var id: String { rawValue }
    var title: String {
        switch self {
        case .expense: "Expense"
        case .income: "Income"
        case .transfer: "Transfer"
        case .fee: "Fee"
        case .recurringBill: "Bill"
        case .cryptoBuy: "Crypto buy"
        case .cryptoSell: "Crypto sell"
        case .adjustment: "Adjustment"
        case .loanGiven: "Lent"
        case .loanRepayment: "Paid back to you"
        case .borrowed: "Borrowed"
        case .debtPaid: "Paid back by you"
        }
    }
    var symbolName: String {
        switch self {
        case .expense: "arrow.up.right"
        case .income: "arrow.down.left"
        case .transfer: "arrow.left.arrow.right"
        case .fee: "percent"
        case .recurringBill: "calendar"
        case .cryptoBuy: "bitcoinsign.circle"
        case .cryptoSell: "arrow.uturn.up.circle"
        case .adjustment: "checkmark.circle"
        case .loanGiven, .debtPaid: "person.crop.circle.badge.minus"
        case .loanRepayment, .borrowed: "person.crop.circle.badge.plus"
        }
    }
    var isCrypto: Bool { self == .cryptoBuy || self == .cryptoSell }
    var isDebt: Bool { [.loanGiven, .loanRepayment, .borrowed, .debtPaid].contains(self) }
    /// Money that left for good: what "spent this month" adds up.
    var isSpending: Bool { self == .expense || self == .recurringBill || self == .fee }
}

/// Currency a fee was charged in. `.token` means units of the coin being traded.
enum FeeCurrency: String, CaseIterable, Identifiable, Sendable {
    case base, usd, token
    var id: String { rawValue }
}

enum BillCategory: String, CaseIterable, Identifiable, Sendable {
    case subscription, rent, mobileLoad, utilities, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .subscription: "Subscription"
        case .rent: "Rent"
        case .mobileLoad: "Mobile load"
        case .utilities: "Utilities"
        case .other: "Other"
        }
    }
    var symbolName: String {
        switch self {
        case .subscription: "play.rectangle"
        case .rent: "house"
        case .mobileLoad: "antenna.radiowaves.left.and.right"
        case .utilities: "bolt"
        case .other: "calendar"
        }
    }
    /// Bills splits its total into subscriptions and everything else.
    var isEssential: Bool { self != .subscription }
}

enum BillingCycle: String, CaseIterable, Identifiable, Sendable {
    case weekly, monthly, yearly
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
