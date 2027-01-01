import Foundation
import SwiftData

extension ModelContext {
    /// Saves, after noting what changed and when, so devices can agree on the latest version.
    /// Everything a person changes goes through here. Prices and rates, which each device fetches itself, don't.
    @MainActor
    func commit(now: Date = .now) throws {
        if hasChanges { try ChangeStamp(context: self, now: now).mark() }
        try save()
    }
}

extension ModelContext {
    /// All of a change reaches the disk, or none of it.
    @MainActor
    func inOneSave<Value>(_ change: () throws -> Value) throws -> Value {
        // Whatever was pending isn't part of this, so a failure here must not undo it.
        if hasChanges { try commit() }
        do {
            let value = try change()
            try commit()
            return value
        } catch {
            rollback()
            throw error
        }
    }
}

/// Compares each touched record with its saved version. SwiftData also lists a record as changed when another
/// one only starts pointing to it, and an account must not count as edited each time something is logged.
@MainActor
private struct ChangeStamp {
    let context: ModelContext
    let now: Date
    private let device = DeviceIdentity.id

    func mark() throws {
        let saved = ModelContext(context.container)
        var changedAnything = false
        // Letting go of a deleted account isn't an edit. Counted as one, it would undo a correction made on the other device.
        let gone = Dictionary(context.deletedModelsArray.compactMap { $0 as? Account }.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        for model in context.insertedModelsArray {
            guard let model = model as? any Stamped else { continue }
            model.updatedAt = now
            model.lastModifiedByDeviceID = device
            changedAnything = true
        }
        // A new record can be listed as changed as well, and has no saved version to compare with.
        let new = Set(context.insertedModelsArray.map(\.persistentModelID))
        for model in context.changedModelsArray where !new.contains(model.persistentModelID) {
            switch model {
            case let bill as RecurringBill:
                guard let old = try original(of: bill, in: saved) else { continue }
                if bill.lastLoggedPeriodKey != old.lastLoggedPeriodKey { bill.periodUpdatedAt = later(than: old.periodUpdatedAt ?? .distantPast); changedAnything = true }
                if hasChanged(bill, since: old, gone) { stamp(bill); changedAnything = true }
            case let model as any Stamped:
                if try hasChanged(model, since: saved, gone) { stamp(model); changedAnything = true }
            default: break
            }
        }
        for model in context.deletedModelsArray {
            guard let model = model as? any Stamped else { continue }
            try remember(model)
            changedAnything = true
        }
        if changedAnything { try LedgerIdentity.current(in: context).isPristine = false }
    }

    private func stamp(_ model: any Stamped) {
        model.updatedAt = later(than: model.updatedAt)
        model.lastModifiedByDeviceID = device
    }

    /// Now, or just after a version from a device whose clock runs ahead. Otherwise that one would undo this change.
    private func later(than previous: Date) -> Date { max(now, previous + 0.001) }

    private func hasChanged<Model: Stamped>(_ model: Model, since saved: ModelContext, _ gone: [UUID: String]) throws -> Bool {
        guard let old = try original(of: model, in: saved) else { return true }
        return hasChanged(model, since: old, gone)
    }

    private func hasChanged<Model: Stamped>(_ model: Model, since old: Model, _ gone: [UUID: String]) -> Bool {
        var before = Model.essence(old)
        before.unlinkAccounts(gone)
        return Model.essence(model) != before
    }

    /// Fetched, because `model(for:)` hands back a record that crashes on first use when the store doesn't have it.
    private func original<Model: Stamped>(of model: Model, in saved: ModelContext) throws -> Model? {
        let id = model.persistentModelID
        return try saved.fetch(FetchDescriptor<Model>(predicate: #Predicate { $0.persistentModelID == id })).first
    }

    private func remember<Model: Stamped>(_ model: Model) throws {
        let id = model.id
        // Logged and removed again before it was ever saved: nobody else knows it.
        // Not `fetchCount`: after a refused save it still counts what was rolled back, and a retry would go unnoted.
        guard try context.fetch(FetchDescriptor<DeletedRecord>(predicate: #Predicate { $0.id == id })).isEmpty else { return }
        context.insert(DeletedRecord(id: id, kind: Model.syncKind, deletedAt: later(than: model.updatedAt), deviceID: device))
    }
}

/// A model that syncs.
protocol Stamped: PersistentModel {
    associatedtype Record: SyncRecord
    var id: UUID { get }
    var updatedAt: Date { get set }
    var lastModifiedByDeviceID: String { get set }
    static var syncKind: SyncRecordKind { get }
    /// Its record without the stamps, and without anything a device works out for itself.
    static func essence(_ model: Self) -> Record
}

extension Account: Stamped {
    static var syncKind: SyncRecordKind { .account }
    static func essence(_ model: Account) -> LedgerBackup.AccountRecord { .init(model).unstamped }
}
extension RecurringBill: Stamped {
    static var syncKind: SyncRecordKind { .bill }
    static func essence(_ model: RecurringBill) -> LedgerBackup.BillRecord {
        var record = LedgerBackup.BillRecord(model).unstamped
        record.lastLoggedPeriodKey = nil
        record.periodUpdatedAt = nil
        return record
    }
}
extension AssetHolding: Stamped {
    static var syncKind: SyncRecordKind { .coin }
    static func essence(_ model: AssetHolding) -> LedgerBackup.CoinRecord {
        var record = LedgerBackup.CoinRecord(model).unstamped
        // Prices are fetched, and positions are replayed from trades.
        record.priceUpdatedAt = nil
        record.isSamplePrice = false
        record.isWatchlistOnly = false
        (record.quantity, record.averageBuyPriceUSD, record.realizedPnLUSD, record.currentPriceUSD, record.change24hPercent) = ("0", "0", "0", "0", nil)
        return record
    }
}
extension Transaction: Stamped {
    static var syncKind: SyncRecordKind { .transaction }
    static func essence(_ model: Transaction) -> LedgerBackup.TransactionRecord { .init(model).unstamped }
}
extension DebtPerson: Stamped {
    static var syncKind: SyncRecordKind { .debtPerson }
    static func essence(_ model: DebtPerson) -> LedgerBackup.DebtPersonRecord { .init(model).unstamped }
}
extension DebtEntry: Stamped {
    static var syncKind: SyncRecordKind { .debt }
    static func essence(_ model: DebtEntry) -> LedgerBackup.DebtRecord {
        var record = LedgerBackup.DebtRecord(model).unstamped
        // Follows from the payments.
        record.isSettled = false
        return record
    }
}
extension DebtPayment: Stamped {
    static var syncKind: SyncRecordKind { .debtPayment }
    static func essence(_ model: DebtPayment) -> LedgerBackup.DebtPaymentRecord { .init(model).unstamped }
}
extension CoolOffItem: Stamped {
    static var syncKind: SyncRecordKind { .coolOff }
    static func essence(_ model: CoolOffItem) -> LedgerBackup.CoolOffRecord { .init(model).unstamped }
}
extension SavingsGoal: Stamped {
    static var syncKind: SyncRecordKind { .savingsGoal }
    static func essence(_ model: SavingsGoal) -> LedgerBackup.SavingsGoalRecord { .init(model).unstamped }
}
