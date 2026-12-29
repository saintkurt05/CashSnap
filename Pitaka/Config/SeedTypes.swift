import Foundation

// The shapes AppDefaults is written in. You shouldn't need to edit this file.

struct InstitutionSeed: Sendable {
    var name: String
    var kind: AccountKind
    var logo: String?
    var card: CardStyle
    var isSpendable: Bool
    var pockets: [PocketSeed]

    init(_ name: String, kind: AccountKind, logo: String? = nil, card: CardStyle = .slate, isSpendable: Bool = true, pockets: [PocketSeed] = []) {
        self.name = name
        self.kind = kind
        self.logo = logo
        self.card = card
        self.isSpendable = isSpendable
        self.pockets = pockets
    }
}

struct PocketSeed: Sendable {
    var name: String
    var isSpendable: Bool

    init(_ name: String, isSpendable: Bool = true) {
        self.name = name
        self.isSpendable = isSpendable
    }
}

struct CoinSeed: Sendable {
    var coinID: String
    var symbol: String
    var name: String
    var assetClass: AssetClass

    init(_ coinID: String, symbol: String, name: String, assetClass: AssetClass) {
        self.coinID = coinID
        self.symbol = symbol
        self.name = name
        self.assetClass = assetClass
    }
}

struct BillSeed: Sendable {
    var name: String
    var category: BillCategory
    var amount: Decimal
    var currencyCode: String
    var cycle: BillingCycle
    var dueDay: Int
    var fundingAccount: String?
    var autoLogExpense: Bool
    var logo: String?

    init(_ name: String, category: BillCategory, amount: Decimal, currencyCode: String = AppDefaults.baseCurrencyCode,
         cycle: BillingCycle = .monthly, dueDay: Int, fundingAccount: String? = nil, autoLogExpense: Bool = false, logo: String? = nil) {
        self.name = name
        self.category = category
        self.amount = amount
        self.currencyCode = currencyCode
        self.cycle = cycle
        self.dueDay = dueDay
        self.fundingAccount = fundingAccount
        self.autoLogExpense = autoLogExpense
        self.logo = logo
    }
}

struct BillLogo: Identifiable, Hashable, Sendable {
    var assetName: String
    var name: String
    var id: String { assetName }

    init(_ assetName: String, name: String) {
        self.assetName = assetName
        self.name = name
    }
}

/// Offered in the account editor. Choosing one also fills in the name, type and card of a new account.
struct AccountLogo: Identifiable, Hashable, Sendable {
    var assetName: String
    var name: String
    var kind: AccountKind
    var card: CardStyle
    var id: String { assetName }

    init(_ assetName: String, name: String, kind: AccountKind, card: CardStyle) {
        self.assetName = assetName
        self.name = name
        self.kind = kind
        self.card = card
    }
}

struct Category: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case expense, income }

    var id: String
    var name: String
    var symbolName: String
    var kind: Kind

    init(_ id: String, _ name: String, symbol: String, kind: Kind) {
        self.id = id
        self.name = name
        symbolName = symbol
        self.kind = kind
    }

    static func find(_ id: String?) -> Category? { AppDefaults.categories.first { $0.id == id } }
}
