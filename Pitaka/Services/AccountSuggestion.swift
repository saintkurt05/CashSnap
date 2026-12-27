import Foundation

/// The account to pre-select: the one last used for this category, else for this type of entry,
/// else the first spendable one. Worked out from the ledger, never stored.
@MainActor
enum AccountSuggestion {
    /// `history` must be newest first.
    static func account(for type: TransactionType, categoryID: String?, history: [Transaction], accounts: [Account]) -> Account? {
        let postable = accounts.postable
        func usable(_ account: Account?) -> Account? { postable.first { $0.id == account?.id } }
        let sameType = history.filter { type.isCrypto ? $0.type.isCrypto && $0.linkID == nil : $0.type == type }
        let last = sameType.first { categoryID != nil && $0.categoryID == categoryID && usable($0.account) != nil } ?? sameType.first { usable($0.account) != nil }
        return usable(last?.account) ?? postable.first(where: \.isSpendable) ?? postable.first
    }
}
