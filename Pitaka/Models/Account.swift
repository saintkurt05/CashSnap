import Foundation
import SwiftData

/// An account in the base currency. An account may hold pockets (sub-accounts); it is then only
/// a container, and money lives in the pockets. Balances always come from the ledger.
@Model
final class Account {
    @Attribute(.unique) var id: UUID
    var name: String
    private(set) var kindRaw: String
    /// Asset name of a logo, or nil for the system icon. Pockets show their institution's.
    var logoName: String?
    private(set) var cardStyleRaw: String?
    /// Whether the money here counts toward Safe-to-Spend.
    var isSpendable: Bool
    private(set) var openingBalanceRaw: String
    var sortOrder: Int
    var isArchived: Bool
    var createdAt: Date
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""

    var parent: Account?
    @Relationship(deleteRule: .deny, inverse: \Account.parent)
    var pockets: [Account] = []

    @Relationship(deleteRule: .deny, inverse: \Transaction.account)
    var transactions: [Transaction] = []
    @Relationship(deleteRule: .deny, inverse: \Transaction.destinationAccount)
    var incomingTransfers: [Transaction] = []
    @Relationship(deleteRule: .nullify, inverse: \RecurringBill.fundingAccount)
    var bills: [RecurringBill] = []

    init(name: String, kind: AccountKind, isSpendable: Bool = true, openingBalance: Decimal = 0, sortOrder: Int = 0) {
        id = UUID()
        self.name = name
        kindRaw = kind.rawValue
        self.isSpendable = isSpendable
        openingBalanceRaw = DecimalStorage.encode(openingBalance)
        self.sortOrder = sortOrder
        isArchived = false
        createdAt = .now
    }

    var kind: AccountKind {
        get { AccountKind(rawValue: kindRaw) ?? .cash }
        set { kindRaw = newValue.rawValue }
    }
    var cardStyle: CardStyle {
        get { cardStyleRaw.flatMap(CardStyle.init) ?? .slate }
        set { cardStyleRaw = newValue.rawValue }
    }
    var openingBalance: Decimal {
        get { DecimalStorage.decode(openingBalanceRaw) }
        set { openingBalanceRaw = DecimalStorage.encode(newValue) }
    }

    var displayLogoName: String? { logoName ?? parent?.logoName }
    var isPocket: Bool { parent != nil }
    /// Containers can't be posted to directly; their pockets can.
    var isContainer: Bool { !pockets.isEmpty }
    var sortedPockets: [Account] { pockets.sorted { $0.sortOrder < $1.sortOrder } }

    var activePockets: [Account] { sortedPockets.filter { !$0.isArchived } }

    /// This account plus its pockets, without archived ones.
    var balance: Decimal {
        let out = transactions.reduce(openingBalance) { $0 + $1.sourceAccountDelta }
        let own = incomingTransfers.reduce(out) { $0 + $1.amount }
        return pockets.reduce(own) { $1.isArchived ? $0 : $0 + $1.balance }
    }
    /// The part of `balance` you can spend. Pockets decide for themselves.
    var spendableBalance: Decimal {
        isContainer ? activePockets.reduce(0) { $0 + $1.spendableBalance } : (isSpendable ? balance : 0)
    }
    /// Every row touching this account or its pockets, newest first, without repeats.
    var allTransactions: [Transaction] {
        let rows = ([self] + pockets).flatMap { $0.transactions + $0.incomingTransfers }
        return Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
            .sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
    }
    /// What a row did to this account's total. A move between two of its pockets nets to the fee.
    func change(from row: Transaction) -> Decimal {
        let ids = Set(([self] + pockets).map(\.id))
        let out = row.account.map { ids.contains($0.id) } == true ? row.sourceAccountDelta : 0
        return row.destinationAccount.map { ids.contains($0.id) } == true ? out + row.amount : out
    }
    var hasActivity: Bool { !transactions.isEmpty || !incomingTransfers.isEmpty }
}

extension Sequence<Account> {
    /// Everything you can spend now. Archived accounts and pockets don't count.
    var spendableTotal: Decimal { postable.reduce(0) { $1.isSpendable ? $0 + $1.balance : $0 } }

    /// Accounts money can be posted to, in card order with pockets under their institution.
    var postable: [Account] {
        filter { !$0.isPocket && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
            .flatMap { $0.isContainer ? $0.activePockets : [$0] }
    }
}
