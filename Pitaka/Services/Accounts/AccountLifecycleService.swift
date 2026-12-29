import Foundation
import SwiftData

/// What would be affected if an account went away.
struct AccountLinks: Equatable, Sendable {
    var transactions = 0
    var bills = 0
    var ious = 0
    /// Rows another balance, a coin or an IOU depends on. They always stay.
    var shared = 0
    var pockets = 0

    var isEmpty: Bool { transactions == 0 && bills == 0 && ious == 0 }

    /// "Linked to 18 transactions and 2 recurring bills"
    var summary: String {
        let parts = [Self.count(transactions, "transaction"), Self.count(bills, "recurring bill"), Self.count(ious, "IOU")].compactMap { $0 }
        return "Linked to \(parts.formatted(.list(type: .and)))"
    }

    private static func count(_ number: Int, _ word: String) -> String? {
        number == 0 ? nil : "\(number.formatted()) \(word)\(number == 1 ? "" : "s")"
    }
}

/// Archives and deletes accounts. Each action is one save, so it happens whole or not at all.
///
/// A deleted account leaves the store, and `ModelContext.commit()` notes a `DeletedRecord` that carries the deletion to the
/// other device. On the main context, because a save from any other one leaves wrong balances on screen.
@MainActor
struct AccountLifecycleService: Sendable {
    enum History: Sendable { case keep, remove }

    let context: ModelContext

    /// Counts the pockets' links too.
    func links(of account: Account) throws -> AccountLinks {
        let family = [account] + account.pockets, ids = Set(family.map(\.id)), rows = account.allTransactions
        return AccountLinks(transactions: rows.count, bills: family.reduce(0) { $0 + $1.bills.count }, ious: try debts(of: ids).count,
                            shared: rows.count { isShared($0, by: ids) }, pockets: account.pockets.count)
    }

    /// Takes an account out of the cards, pickers and totals. Its history stays, and `unarchive` undoes it.
    func archive(_ account: Account) throws { try setArchived(true, account) }
    func unarchive(_ account: Account) throws { try setArchived(false, account) }

    private func setArchived(_ isArchived: Bool, _ account: Account) throws {
        guard account.modelContext != nil else { throw LedgerError.changedMeanwhile }
        try context.inOneSave { account.isArchived = isArchived }
    }

    /// Deletes an account and its pockets. Rows that stay keep its name, and its bills ask for another account.
    func delete(_ account: Account, history: History = .keep) throws {
        guard account.modelContext != nil else { throw LedgerError.changedMeanwhile }
        let family = [account] + account.pockets, ids = Set(family.map(\.id)), rows = account.allTransactions
        try context.inOneSave {
            let removed = history == .remove ? rows.filter { !isShared($0, by: ids) } : []
            // Unlink first: accounts refuse deletion while anything still points to them.
            for row in rows {
                if let own = row.account, ids.contains(own.id) { (row.accountNameSnapshot, row.account) = (own.name, nil) }
                if let own = row.destinationAccount, ids.contains(own.id) { (row.destinationNameSnapshot, row.destinationAccount) = (own.name, nil) }
            }
            for bill in family.flatMap(\.bills) { bill.fundingAccount = nil }
            for debt in try context.fetch(FetchDescriptor<DebtEntry>()) {
                if let id = debt.fundingAccountID, ids.contains(id) { debt.fundingAccountID = nil }
                for payment in debt.payments { if let id = payment.receivedAccountID, ids.contains(id) { payment.receivedAccountID = nil } }
            }
            for pocket in account.pockets { pocket.parent = nil }
            removed.forEach(context.delete)
            family.forEach(context.delete)
            // Bills stay marked as paid: a payment that was made doesn't become due again.
            let ledger = LedgerService(context: context)
            try removed.forEach(ledger.reopenCoolOff)
        }
        OwnAccounts.forget(ids)
    }

    /// Deleting such a row would change another account, a coin position or an IOU.
    private func isShared(_ row: Transaction, by ids: Set<UUID>) -> Bool {
        row.type.isCrypto || row.debtEntryID != nil || [row.account, row.destinationAccount].compactMap(\.?.id).contains { !ids.contains($0) }
    }

    private func debts(of ids: Set<UUID>) throws -> [DebtEntry] {
        try context.fetch(FetchDescriptor<DebtEntry>()).filter { debt in
            ([debt.fundingAccountID] + debt.payments.map(\.receivedAccountID)).contains { $0.map(ids.contains) ?? false }
        }
    }
}
