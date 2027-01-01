import Foundation
import SwiftData

/// Remembers that something was deleted, so another device doesn't bring it back.
///
/// Kept here rather than as an `isDeleted` flag on each model: SwiftData already uses that name and resets
/// it after every save, and a deleted entry that stays in the ledger would have to be left out of every total by hand.
@Model
final class DeletedRecord {
    @Attribute(.unique) var id: UUID
    private(set) var kindRaw: String
    var deletedAt: Date = Date()
    var deviceID: String = ""

    init(id: UUID, kind: SyncRecordKind, deletedAt: Date, deviceID: String) {
        self.id = id
        kindRaw = kind.rawValue
        self.deletedAt = deletedAt
        self.deviceID = deviceID
    }
    var kind: SyncRecordKind? { SyncRecordKind(rawValue: kindRaw) }
}

/// Raw values are stored and sent to other devices: never rename one.
enum SyncRecordKind: String, Codable, Sendable {
    case account, bill, coin, transaction, debtPerson, debt, debtPayment, coolOff, savingsGoal
}

/// Which ledger this is. Devices that have synced share one id; a new install, or a restored backup, has its own.
/// Two ledgers with different ids were never one, so merging them would double every balance.
@Model
final class LedgerIdentity {
    @Attribute(.unique) var ledgerID: UUID
    /// Nothing was entered yet: only the starter accounts are here, and another device's ledger may replace them.
    var isPristine: Bool = false

    init(isPristine: Bool) {
        ledgerID = UUID()
        self.isPristine = isPristine
    }

    /// The one row there is, made on first use.
    @MainActor static func current(in context: ModelContext) throws -> LedgerIdentity {
        if let known = try context.fetch(FetchDescriptor<LedgerIdentity>()).first { return known }
        let new = LedgerIdentity(isPristine: try !hasOwnContent(context))
        context.insert(new)
        return new
    }

    /// For a ledger from before syncing existed, where nothing noted whether it was ever used.
    @MainActor private static func hasOwnContent(_ context: ModelContext) throws -> Bool {
        if try context.fetchCount(FetchDescriptor<Transaction>()) > 0 || context.fetchCount(FetchDescriptor<DebtPerson>()) > 0 { return true }
        if try context.fetch(FetchDescriptor<Account>()).contains(where: { $0.openingBalance != 0 }) { return true }
        let starters = Dictionary(AppDefaults.bills.map { ($0.name, $0.amount) }, uniquingKeysWith: { first, _ in first })
        return try context.fetch(FetchDescriptor<RecurringBill>()).contains { starters[$0.name] != $0.amount || $0.lastLoggedPeriodKey != nil }
    }
}
