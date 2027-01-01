import Foundation
import SwiftData

/// Reads the ledger into an envelope and merges one back in.
///
/// `SyncMerge` below decides what the result is, as plain values. This only moves it in and out of the store:
/// reading, merging and the backup happen in the background, and the one save happens on the main context,
/// because a save from any other context leaves deleted entries in the balances on screen.
@ModelActor
actor SyncMergeEngine: SyncMerging {
    private var backups = SyncBackups()
    private var preferences = SyncPreferences()

    init(modelContainer: ModelContainer, backupFolder: URL, settingsSuite: String? = nil, deviceID: String = DeviceIdentity.id) {
        self.modelContainer = modelContainer
        modelExecutor = DefaultSerialModelExecutor(modelContext: ModelContext(modelContainer))
        backups = SyncBackups(folder: backupFolder)
        preferences = SyncPreferences(suiteName: settingsSuite, deviceID: deviceID)
    }

    func makeEnvelope(lastKnownPeerSyncAt: Date?) async throws -> SyncEnvelope {
        let store = LedgerStore(container: modelContainer, preferences: preferences)
        try await store.settle()
        return try await inBackground {
            try SyncEnvelope(store.read().shared, lastKnownPeerSyncAt: lastKnownPeerSyncAt, deviceID: store.preferences.deviceID)
        }
    }

    func merge(_ envelope: SyncEnvelope, choice: LedgerChoice?) async throws -> SyncMergeReport {
        let remote = try await inBackground { try envelope.verifiedPayload() }
        let report = try await replaceLedger { local in
            let (merged, report) = try SyncMerge.merge(local: local, remote: remote, choice: choice)
            // A new price alone isn't worth pushing out the backup of a real change.
            return Replacement(payload: merged, report: report, backsUp: merged.withoutPrices != local.withoutPrices)
        } backUp: { [backups] in try backups.save($0, as: .latest) }
        // The next sync's backup is of the new ledger, so the one given up is also kept apart.
        if choice != nil, report.replacedLedger { backups.keepLatestAsGivenUp() }
        return report
    }

    func latestBackupDate() async -> Date? { backups.latestDate }

    /// The state it replaces is kept too, but in a file of its own. The pre-sync backup stays the latest one, so restoring
    /// twice gives the same ledger twice instead of switching back. `undoRestore()` returns to the newest replaced state.
    func restoreLatestBackup() async throws { try await restore(backups.latest) }

    func givenUpLedgerDate() async -> Date? { backups.givenUpDate }
    func restoreGivenUpLedger() async throws { try await restore(backups.givenUp) }

    /// Puts back what the last `restoreLatestBackup()` replaced.
    func undoRestore() async throws { try await restore(backups.newestReplaced) }

    func deleteBackups() async { backups.deleteAll() }

    private func restore(_ file: URL?) async throws {
        guard let file else { throw SyncError.noBackup }
        let saved = try await inBackground {
            do { return try JSONDecoder().decode(SyncEnvelope.self, from: Data(contentsOf: file)).verifiedPayload() } catch {
                throw SyncError.unusable("The backup from before the sync is damaged, so nothing was changed. Use a backup file in Settings instead.")
            }
        }
        _ = try await replaceLedger { local in
            // Already restored. Backing up again would only bury the state that is worth going back to.
            guard saved.contents != local.contents else { return Replacement(payload: local, report: SyncMergeReport(syncedAt: .now), backsUp: false) }
            var restored = saved
            // As in `LedgerBackup.restore`: an older copy must not quietly merge into a newer ledger, so the next sync asks.
            restored.ledgerID = UUID()
            restored.isPristine = false
            restored.deletions = []
            // Left unstamped, so the settings count as chosen now.
            restored.preferences.updatedAt = nil
            return Replacement(payload: restored, report: SyncMergeReport(syncedAt: .now), backsUp: true)
        } backUp: { [backups] in try backups.save($0, as: .replaced) }
    }

    private struct Replacement: Sendable {
        var payload: SyncPayload
        var report: SyncMergeReport
        var backsUp: Bool
    }

    /// Reads, works out the new ledger, backs up and saves. Starts over if something was logged in the meantime.
    private func replaceLedger(_ change: @Sendable @escaping (SyncPayload) throws -> Replacement,
                               backUp: @Sendable @escaping (SyncEnvelope) throws -> SyncBackups.Undo) async throws -> SyncMergeReport {
        let store = LedgerStore(container: modelContainer, preferences: preferences)
        for _ in 0..<5 {
            try await store.settle()
            let (local, new, undo) = try await inBackground {
                let local = try store.read(), new = try change(local)
                guard new.payload.isSame(as: local) == false else { return (local, new, SyncBackups.Undo?.none) }
                do { try new.payload.ledger.validate() } catch { throw SyncError.unusable(error.localizedDescription) }
                guard new.backsUp else { return (local, new, SyncBackups.Undo?.none) }
                do { return (local, new, try backUp(SyncEnvelope(local, deviceID: store.preferences.deviceID))) } catch { throw SyncError.notSaved }
            }
            if new.payload.isSame(as: local) { return new.report }
            do {
                if try await store.write(new.payload, over: local) {
                    backups.prune()
                    return new.report
                }
                undo?.callAsFunction()
            } catch {
                undo?.callAsFunction()
                throw error
            }
        }
        throw SyncError.notSaved
    }

    /// A model actor made on the main thread may run there, so the heavy work says where it runs.
    private func inBackground<Value: Sendable>(_ work: @Sendable @escaping () throws -> Value) async throws -> Value {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }
}

// MARK: The store

/// The ledger as a `SyncPayload`, in and out.
private struct LedgerStore: Sendable {
    let container: ModelContainer
    let preferences: SyncPreferences

    /// Saves what is pending, and gives the ledger its lasting id if it has none, so a read from the store is complete.
    @MainActor func settle() throws {
        let context = container.mainContext
        do {
            if context.hasChanges { try context.commit() }
            _ = try LedgerIdentity.current(in: context)
            if context.hasChanges { try context.save() }
        } catch { throw SyncError.notSaved }
    }

    func read() throws -> SyncPayload {
        do { return try read(ModelContext(container)) } catch { throw SyncError.notSaved }
    }

    private func read(_ context: ModelContext) throws -> SyncPayload {
        func records<Model: PersistentModel, Record: SyncRecord>(_ make: (Model) -> Record) throws -> [Record] {
            try context.fetch(FetchDescriptor<Model>()).map(make).sorted(by: LedgerBackup.oldestFirst)
        }
        let rates = try context.fetch(FetchDescriptor<FXRateSnapshot>()).map {
            LedgerBackup.RateRecord(id: $0.id, rate: ExactDecimalString($0.rate), baseCurrencyCode: $0.baseCurrencyCode, source: $0.source,
                                    publishedAt: $0.publishedAt, fetchedAt: $0.fetchedAt)
        }.sorted { ($0.fetchedAt, $0.id.uuidString) < ($1.fetchedAt, $1.id.uuidString) }
        let ledger = LedgerBackup(createdAt: .now, baseCurrencyCode: AppDefaults.baseCurrencyCode, accounts: try records(AccountDTO.init),
                                  bills: try records(RecurringBillDTO.init), coins: try records(CryptoHoldingDTO.init), transactions: try records(TransactionDTO.init),
                                  rates: rates, debtPeople: try records(DebtPersonDTO.init), debts: try records(DebtEntryDTO.init),
                                  debtPayments: try records(DebtPaymentDTO.init), coolOffs: try records(CoolOffItemDTO.init),
                                  savingsGoals: try records(SavingsGoalDTO.init))
        guard let identity = try context.fetch(FetchDescriptor<LedgerIdentity>()).first else { throw SyncError.notSaved }
        let deletions = try context.fetch(FetchDescriptor<DeletedRecord>()).compactMap { record in
            record.kind.map { DeletionDTO(id: record.id, kind: $0, deletedAt: record.deletedAt, deviceID: record.deviceID) }
        }
        return SyncPayload(ledgerID: identity.ledgerID, isPristine: identity.isPristine, ledger: ledger,
                           deletions: deletions.sorted(by: DeletionDTO.inOrder), preferences: preferences.current())
    }

    /// Replaces the ledger in one save, or changes nothing. False when it is no longer `expected`.
    ///
    /// Nothing here awaits, so nobody can log an entry between the check and the save.
    @MainActor func write(_ payload: SyncPayload, over expected: SyncPayload) throws -> Bool {
        try settle()
        let context = container.mainContext
        do {
            guard try read(context).isSame(as: expected) else { return false }
            try payload.ledger.replaceEverything(in: context)

            let wanted = Dictionary(payload.deletions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var known: Set<UUID> = []
            for record in try context.fetch(FetchDescriptor<DeletedRecord>()) {
                guard let deletion = wanted[record.id] else { context.delete(record); continue }
                (record.deletedAt, record.deviceID) = (deletion.deletedAt, deletion.deviceID)
                known.insert(record.id)
            }
            for deletion in payload.deletions where !known.contains(deletion.id) {
                context.insert(DeletedRecord(id: deletion.id, kind: deletion.kind, deletedAt: deletion.deletedAt, deviceID: deletion.deviceID))
            }
            let identity = try LedgerIdentity.current(in: context)
            (identity.ledgerID, identity.isPristine) = (payload.ledgerID, payload.isPristine)
            // Not `commit()`: a merged record keeps the stamp it came with.
            try context.save()
        } catch {
            context.rollback()
            throw SyncError.notSaved
        }
        preferences.apply(payload.preferences)
        return true
    }
}

/// The synced settings. They are plain `UserDefaults` keys that nothing stamps, so a change is noticed by comparing.
private struct SyncPreferences: Sendable {
    private static let key = "syncedPreferences"
    /// Nil for the app's own settings. The name, because `UserDefaults` itself isn't `Sendable`.
    let suiteName: String?
    let deviceID: String
    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    init(suiteName: String? = nil, deviceID: String = DeviceIdentity.id) { (self.suiteName, self.deviceID) = (suiteName, deviceID) }

    func current(now: Date = .now) -> SyncPreferencesDTO {
        var found = SyncPreferencesDTO(payday: defaults.string(forKey: PaydaySchedule.storageKey), safetyBuffer: defaults.string(forKey: SafeToSpendCalculator.bufferKey),
                                       categoryLimits: defaults.string(forKey: CategoryLimits.storageKey), countsOwedToYou: defaults.bool(forKey: NetWorth.countsOwedKey))
        let last = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SyncPreferencesDTO.self, from: $0) }
        if let last, last.values == found { return last }
        // Never chosen, so it has no date and can't win over a real choice.
        if last == nil, found.payday == nil, found.safetyBuffer == nil, found.categoryLimits == nil, !found.countsOwedToYou { return found }
        (found.updatedAt, found.changedBy) = (now, deviceID)
        remember(found)
        return found
    }

    func apply(_ new: SyncPreferencesDTO) {
        guard new != current() else { return }
        func set(_ value: String?, _ key: String) { if defaults.string(forKey: key) != value { defaults.set(value, forKey: key) } }
        set(new.payday, PaydaySchedule.storageKey)
        set(new.safetyBuffer, SafeToSpendCalculator.bufferKey)
        set(new.categoryLimits, CategoryLimits.storageKey)
        if defaults.bool(forKey: NetWorth.countsOwedKey) != new.countsOwedToYou { defaults.set(new.countsOwedToYou, forKey: NetWorth.countsOwedKey) }
        if new.updatedAt != nil { remember(new) } else { defaults.removeObject(forKey: Self.key) }
    }

    private func remember(_ preferences: SyncPreferencesDTO) { defaults.set(try? JSONEncoder().encode(preferences), forKey: Self.key) }
}

// MARK: Backups

/// Copies of the ledger from just before a sync or a restore changed it. Five in all, and the ledger that was given up.
private struct SyncBackups: Sendable {
    enum Kind: Sendable { case latest, replaced }
    static let limit = 5
    var folder = URL.applicationSupportDirectory.appending(path: "SyncBackups")

    private var latestURL: URL { folder.appending(path: "pre-sync-latest.json") }
    var latest: URL? { FileManager.default.fileExists(atPath: latestURL.path) ? latestURL : nil }
    var latestDate: Date? { latest.map(Self.date) }

    /// The ledger that made way when the person chose the other device's. Only another such choice replaces it.
    private var givenUpURL: URL { folder.appending(path: "given-up-ledger.json") }
    var givenUp: URL? { FileManager.default.fileExists(atPath: givenUpURL.path) ? givenUpURL : nil }
    var givenUpDate: Date? { givenUp.map(Self.date) }

    func keepLatestAsGivenUp() {
        guard let latest else { return }
        let new = folder.appending(path: "given-up-new.json")
        try? FileManager.default.removeItem(at: new)
        // Copied in full first, so a full disk can't cost the previous one. A copy keeps its date.
        guard (try? FileManager.default.copyItem(at: latest, to: new)) != nil else { return }
        if givenUp == nil { try? FileManager.default.moveItem(at: new, to: givenUpURL) } else { _ = try? FileManager.default.replaceItemAt(givenUpURL, withItemAt: new) }
    }
    var newestReplaced: URL? { files.first { $0.lastPathComponent.hasPrefix("before-restore-") } }

    /// Takes back a backup of a change that then wasn't made, so it can't push out a useful one.
    struct Undo: Sendable {
        fileprivate let file: URL
        fileprivate let previous: URL?
        func callAsFunction() {
            if let previous { _ = try? FileManager.default.replaceItemAt(file, withItemAt: previous) } else { try? FileManager.default.removeItem(at: file) }
        }
    }

    func save(_ envelope: SyncEnvelope, as kind: Kind) throws -> Undo {
        let data = try JSONEncoder().encode(envelope)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUnlessOpen]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        guard kind == .latest else {
            let file = dated("before-restore", .now)
            try data.write(to: file, options: options)
            return Undo(file: file, previous: nil)
        }
        // Written in full before the old one moves, so a full disk can't leave no backup at all.
        let new = folder.appending(path: "pre-sync-new.json")
        try data.write(to: new, options: options)
        let previous = latest.map { dated("pre-sync", Self.date($0)) }
        if let previous { try FileManager.default.moveItem(at: latestURL, to: previous) }
        do { try FileManager.default.moveItem(at: new, to: latestURL) } catch {
            if let previous { try? FileManager.default.moveItem(at: previous, to: latestURL) }
            throw error
        }
        return Undo(file: latestURL, previous: previous)
    }

    /// Drops the oldest ones. The latest pre-sync backup always stays.
    func prune() {
        let others = files.filter { $0.lastPathComponent != latestURL.lastPathComponent }
        for file in others.dropFirst(Self.limit - (latest == nil ? 0 : 1)) { try? FileManager.default.removeItem(at: file) }
    }

    func deleteAll() { try? FileManager.default.removeItem(at: folder) }

    /// Newest first.
    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("given-up-") }
            .map { ($0, Self.date($0)) }.sorted { ($0.1, $0.0.path) > ($1.1, $1.0.path) }.map(\.0)
    }

    private func dated(_ name: String, _ date: Date) -> URL {
        let time = date.formatted(.iso8601.year().month().day().timeZone(separator: .omitted).time(includingFractionalSeconds: true).timeSeparator(.omitted))
        let file = folder.appending(path: "\(name)-\(time).json")
        return FileManager.default.fileExists(atPath: file.path) ? folder.appending(path: "\(name)-\(time)-\(UUID().uuidString.prefix(8)).json") : file
    }

    /// Moving a file keeps this date.
    private static func date(_ file: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast
    }
}

// MARK: - Merging

/// Two ledgers in, one out. The same two always give the same one, whichever device does it, and doing it again changes nothing.
enum SyncMerge {
    static func merge(local: SyncPayload, remote: SyncPayload, choice: LedgerChoice? = nil, now: Date = .now) throws -> (payload: SyncPayload, report: SyncMergeReport) {
        let mine = local.shared, theirs = remote.shared
        var result: SyncPayload
        var duplicates: Set<UUID> = []
        var report = SyncMergeReport(syncedAt: now)

        if mine.ledgerID == theirs.ledgerID {
            var merger = LedgerMerger(mine, theirs)
            result = try merger.merged()
            duplicates = merger.duplicates
        } else {
            let keepsMine: Bool
            switch (mine.isPristine, theirs.isPristine) {
            case (true, true): keepsMine = mine.ledgerID.uuidString < theirs.ledgerID.uuidString
            case (true, false): keepsMine = false
            case (false, true): keepsMine = true
            case (false, false):
                guard let choice else { throw SyncError.separateLedgers }
                keepsMine = choice == .keepMine
            }
            result = keepsMine ? mine : theirs
            // Nobody was asked, so a setting chosen on the untouched device isn't lost.
            if mine.isPristine || theirs.isPristine { result.preferences = .merging(mine.preferences, theirs.preferences) }
            report.replacedLedger = !keepsMine
        }
        report.count(from: mine.ledger, to: result.ledger, duplicates: duplicates)

        // What stays on each device.
        result.ledger.createdAt = max(local.ledger.createdAt, remote.ledger.createdAt)
        result.ledger.rates = local.ledger.rates
        let contacts = Dictionary((local.ledger.debtPeople ?? []).map { ($0.id, $0.contactIdentifier) }, uniquingKeysWith: { first, _ in first })
        result.ledger.debtPeople = result.ledger.debtPeople?.map { person in
            var person = person
            person.contactIdentifier = contacts[person.id] ?? nil
            return person
        }
        return (result, report)
    }
}

/// Every version of one kind of record, and which of them are still there.
private struct Table<Record: SyncRecord> {
    var all: [UUID: Record] = [:]
    var live: Set<UUID> = []

    subscript(id: UUID?) -> Record? { id.flatMap { live.contains($0) ? all[$0] : nil } }
    var ids: [UUID] { live.compactMap { all[$0] }.sorted(by: LedgerBackup.oldestFirst).map(\.id) }
    var records: [Record] { live.compactMap { all[$0] }.sorted(by: LedgerBackup.oldestFirst) }

    mutating func unlinkAccounts(_ names: [UUID: String]) {
        guard !names.isEmpty else { return }
        for id in all.keys { all[id]?.unlinkAccounts(names) }
    }

    mutating func keep(_ id: UUID?) { if let id, all[id] != nil { live.insert(id) } }
}

private struct LedgerMerger {
    private let mine: SyncPayload, theirs: SyncPayload
    /// Both devices' deletions, including those a newer edit or an entry that needs the record overrules.
    private var deletions: [UUID: DeletionDTO]
    private var accounts: Table<AccountDTO>, bills: Table<RecurringBillDTO>, coins: Table<CryptoHoldingDTO>, rows: Table<TransactionDTO>
    private var people: Table<DebtPersonDTO>, debts: Table<DebtEntryDTO>, payments: Table<DebtPaymentDTO>
    private var coolOffs: Table<CoolOffItemDTO>, goals: Table<SavingsGoalDTO>
    private var onMine: Set<UUID>, onTheirs: Set<UUID>
    /// Copies of a payment that were folded into another one.
    private(set) var duplicates: Set<UUID> = []

    init(_ mine: SyncPayload, _ theirs: SyncPayload) {
        (self.mine, self.theirs) = (mine, theirs)
        let deletions = Dictionary((mine.deletions + theirs.deletions).map { ($0.id, $0) }, uniquingKeysWith: DeletionDTO.newest)
        func table<Record: LinkedRecord>(_ records: (LedgerBackup) -> [Record]) -> Table<Record> {
            Table(all: Dictionary((records(mine.ledger) + records(theirs.ledger)).map { ($0.id, $0) }) { $0.newest($1, deletions: deletions) })
        }
        self.deletions = deletions
        accounts = table(\.accounts)
        bills = table(\.bills)
        coins = table(\.coins)
        rows = table(\.transactions)
        people = table { $0.debtPeople ?? [] }
        debts = table { $0.debts ?? [] }
        payments = table { $0.debtPayments ?? [] }
        coolOffs = table { $0.coolOffs ?? [] }
        goals = table { $0.savingsGoals ?? [] }
        // Deleting an account is final. Nothing brings it back: not a later edit, nor something logged there in the meantime.
        let gone = accounts.all.filter { deletions[$0.key] != nil }.mapValues(\.name)
        accounts.unlinkAccounts(gone)
        bills.unlinkAccounts(gone)
        rows.unlinkAccounts(gone)
        debts.unlinkAccounts(gone)
        payments.unlinkAccounts(gone)
        accounts.live = Set(accounts.all.keys).subtracting(gone.keys)
        onMine = Set(mine.ledger.transactions.map(\.id))
        onTheirs = Set(theirs.ledger.transactions.map(\.id))
    }

    mutating func merged() throws -> SyncPayload {
        // Each round that combines something removes a record, so this ends.
        repeat { findSurvivors() } while combineCoins() || combineBillPayments() || combineReferences() || combineRepayments()
        unlinkDeletedBills()
        mergeBillPeriods()
        settleIOUs()
        settleCoolOffs()
        try replayCoins()

        let ledger = LedgerBackup(createdAt: mine.ledger.createdAt, baseCurrencyCode: mine.ledger.baseCurrencyCode, accounts: accounts.records, bills: bills.records,
                                  coins: coins.records, transactions: rows.records, rates: [], debtPeople: people.records, debts: debts.records, debtPayments: payments.records,
                                  coolOffs: coolOffs.records, savingsGoals: goals.records)
        let live = accounts.live.union(bills.live).union(coins.live).union(rows.live).union(people.live).union(debts.live).union(payments.live).union(coolOffs.live).union(goals.live)
        return SyncPayload(ledgerID: mine.ledgerID, isPristine: mine.isPristine && theirs.isPristine, ledger: ledger,
                           deletions: deletions.values.filter { !live.contains($0.id) }.sorted(by: DeletionDTO.inOrder),
                           preferences: .merging(mine.preferences, theirs.preferences))
    }

    // MARK: Deletions

    /// Except for an account's, a deletion wins unless the record was edited later, or something that is still here can't do without it.
    private mutating func findSurvivors() {
        func undeleted<Record: SyncRecord>(_ table: Table<Record>) -> Set<UUID> {
            Set(table.all.values.filter { record in deletions[record.id].map { $0.deletedAt < record.stamp } ?? true }.map(\.id))
        }
        bills.live = undeleted(bills)
        coins.live = undeleted(coins)
        rows.live = undeleted(rows)
        people.live = undeleted(people)
        debts.live = undeleted(debts)
        payments.live = undeleted(payments)
        coolOffs.live = undeleted(coolOffs)
        goals.live = undeleted(goals)

        let halves = Dictionary(grouping: rows.all.values.filter { $0.linkID != nil }, by: \.linkID)
        let repayments = Dictionary(grouping: payments.all.values.filter { $0.transactionID != nil }, by: \.transactionID)
        var count = -1
        while count != coins.live.count + rows.live.count + people.live.count + debts.live.count + payments.live.count {
            count = coins.live.count + rows.live.count + people.live.count + debts.live.count + payments.live.count
            for payment in payments.live.compactMap({ payments.all[$0] }) {
                debts.keep(payment.debtID)
                rows.keep(payment.transactionID)
            }
            for debt in debts.live.compactMap({ debts.all[$0] }) {
                people.keep(debt.personID)
                rows.keep(debt.sourceTransactionID)
            }
            for row in rows.live.compactMap({ rows.all[$0] }) {
                coins.keep(row.coinRecordID)
                debts.keep(row.debtEntryID)
                // Half a conversion, or a repayment that repays nothing, would be wrong.
                if row.linkID != nil { halves[row.linkID]?.forEach { rows.keep($0.id) } }
                if row.debtEntryID != nil { repayments[row.id]?.forEach { payments.keep($0.id) } }
            }
        }
    }

    /// Payments logged for a deleted bill stay, and keep its name, as in `LedgerService.delete(_: RecurringBill)`.
    private mutating func unlinkDeletedBills() {
        for id in rows.live {
            guard let billID = rows.all[id]?.billID, bills[billID] == nil else { continue }
            if rows.all[id]?.note.isEmpty == true { rows.all[id]?.note = bills.all[billID]?.name ?? "" }
            rows.all[id]?.billID = nil
        }
    }

    // MARK: Duplicates

    private mutating func forget(_ record: some SyncRecord, _ kind: SyncRecordKind) {
        // Dated like the record itself: enough to remove it, and a later edit still wins.
        let deletion = DeletionDTO(id: record.id, kind: kind, deletedAt: record.stamp, deviceID: record.changedBy ?? "")
        deletions[record.id] = deletions[record.id].map { DeletionDTO.newest($0, deletion) } ?? deletion
    }

    /// The same coin added on both devices becomes one, under the older id.
    private mutating func combineCoins() -> Bool {
        var didCombine = false
        for copies in Dictionary(grouping: coins.records, by: \.coinID).values where copies.count > 1 {
            let first = copies[0]
            var kept = first
            for var copy in copies.dropFirst() {
                forget(copy, .coin)
                coins.all[copy.id] = nil
                for id in rows.all.keys where rows.all[id]?.coinRecordID == copy.id { rows.all[id]?.coinRecordID = first.id }
                (copy.id, copy.createdAt) = (first.id, first.createdAt)
                kept = kept.newest(copy, deletions: deletions)
            }
            coins.all[first.id] = kept
            didCombine = true
        }
        return didCombine
    }

    /// One payment per bill and period.
    private mutating func combineBillPayments() -> Bool {
        var didCombine = false
        let paid = Dictionary(grouping: rows.records.filter { $0.billPayment != nil }, by: \.billPayment)
        for copies in paid.values where copies.count > 1 {
            let ordered = copies.sorted(by: Self.isKeptOver)
            for copy in ordered.dropFirst() { fold(copy.id, into: ordered[0].id) }
            didCombine = true
        }
        return didCombine
    }

    /// One payment that each device logged by itself, such as from the bank's message here and by hand there.
    ///
    /// Only a row the other device doesn't have can be such a copy. Two rows that are together on either device were both seen
    /// there, and stay. After a merge both devices are in that position, so the answer never changes on the way back.
    private mutating func combineReferences() -> Bool {
        var didCombine = false
        let same = Dictionary(grouping: rows.records.filter { $0.paymentKey != nil }, by: \.paymentKey)
        for copies in same.values where copies.count > 1 {
            let others = copies.filter { !onMine.contains($0.id) }
            let pairs = copies.filter { !onTheirs.contains($0.id) }.flatMap { row in others.map { [row, $0].sorted(by: Self.isKeptOver) } }
            // The closest dates belong together. The ids settle a tie, so both devices pair them alike.
            func rank(_ pair: [TransactionDTO]) -> (TimeInterval, String, String) {
                (abs(pair[0].date.timeIntervalSince(pair[1].date)), pair[0].id.uuidString, pair[1].id.uuidString)
            }
            var used: Set<UUID> = []
            for pair in pairs.sorted(by: { rank($0) < rank($1) }) where used.isDisjoint(with: pair.map(\.id)) && areOnePayment(pair[0], pair[1]) {
                fold(pair[1].id, into: pair[0].id)
                used.formUnion(pair.map(\.id))
                didCombine = true
            }
        }
        return didCombine
    }

    /// False when joining them would say something untrue about a bill or an IOU. Both then stay, for the person to sort out.
    private func areOnePayment(_ a: TransactionDTO, _ b: TransactionDTO) -> Bool {
        // An account number typed as the reference comes back with every monthly payment.
        guard abs(a.date.timeIntervalSince(b.date)) <= 3 * 86_400 else { return false }
        // Same bill and period was handled before, so these paid different ones.
        if a.billID != nil, b.billID != nil { return false }
        if a.isLinked && b.isLinked && (a.billID != nil || b.billID != nil) { return false }
        guard a.debtEntryID != nil, b.debtEntryID != nil else { return true }
        let ids = [a.id, b.id]
        guard !debts.live.contains(where: { debts.all[$0]?.sourceTransactionID.map(ids.contains) ?? false }) else { return false }
        // Both were applied to IOUs. That is one repayment only if the money covers everything it was applied to.
        let repaid = payments.records.filter { $0.transactionID.map(ids.contains) ?? false }
        let byDebt = Dictionary(repaid.map { ($0.debtID, $0.amount.value) }, uniquingKeysWith: { first, _ in first })
        return byDebt.values.reduce(0, +) <= a.amount.value
    }

    /// Linked to a bill or an IOU first, then a transfer, which also knows where the money went, then the oldest.
    private static func isKeptOver(_ a: TransactionDTO, _ b: TransactionDTO) -> Bool {
        func rank(_ row: TransactionDTO) -> (Int, Int, Date, String) {
            (row.isLinked ? 0 : 1, row.type == TransactionType.transfer.rawValue ? 0 : 1, row.createdAt, row.id.uuidString)
        }
        return rank(a) < rank(b)
    }

    private mutating func fold(_ copy: UUID, into kept: UUID) {
        guard let row = rows.all[copy] else { return }
        for id in debts.all.keys where debts.all[id]?.sourceTransactionID == copy { debts.all[id]?.sourceTransactionID = kept }
        for id in payments.all.keys where payments.all[id]?.transactionID == copy { payments.all[id]?.transactionID = kept }
        if rows.all[kept]?.debtEntryID == nil { rows.all[kept]?.debtEntryID = row.debtEntryID }
        if rows.all[kept]?.coolOffItemID == nil { rows.all[kept]?.coolOffItemID = row.coolOffItemID }
        if onMine.contains(copy) { onMine.insert(kept) }
        if onTheirs.contains(copy) { onTheirs.insert(kept) }
        forget(row, .transaction)
        rows.all[copy] = nil
        duplicates.insert(copy)
    }

    /// Money that arrived once repays an IOU once, even if both devices applied it.
    private mutating func combineRepayments() -> Bool {
        struct Key: Hashable { var row: UUID, debt: UUID? }
        var seen: Set<Key> = [], didCombine = false
        for payment in payments.records {
            guard let row = payment.transactionID, !seen.insert(Key(row: row, debt: payment.debtID)).inserted else { continue }
            forget(payment, .debtPayment)
            payments.all[payment.id] = nil
            didCombine = true
        }
        return didCombine
    }

    // MARK: What follows from the records

    /// The last logged period merges by its own date, so an automatic payment here doesn't undo a rename there.
    private mutating func mergeBillPeriods() {
        let versions = Dictionary(grouping: mine.ledger.bills + theirs.ledger.bills, by: \.id)
        let paid = Dictionary(grouping: rows.records.compactMap(\.billPayment), by: \.bill).mapValues { Set($0.map(\.period)) }
        for id in bills.live {
            guard let bill = bills.all[id], let cycle = BillingCycle(rawValue: bill.billingCycle) else { continue }
            // Keys of different cycles don't compare: a weekly one on a monthly bill would hide a year of payments.
            let fitting = (versions[id] ?? []).filter { $0.lastLoggedPeriodKey.map { PeriodKey.fits($0, cycle) } ?? true }
            func rank(_ bill: RecurringBillDTO) -> (Date, String) { (bill.periodUpdatedAt ?? .distantPast, bill.lastLoggedPeriodKey ?? "") }
            let newest = fitting.max { rank($0) < rank($1) }
            var key = newest?.lastLoggedPeriodKey
            // Never behind a payment that is here, but never past an unpaid period either: that one is still due.
            let furthest = fitting.compactMap(\.lastLoggedPeriodKey).max() ?? ""
            while let current = key, let next = PeriodKey.after(current, cycle), next <= furthest, paid[id]?.contains(next) == true { key = next }
            bills.all[id]?.lastLoggedPeriodKey = key
            bills.all[id]?.periodUpdatedAt = newest == nil ? versions[id]?.compactMap(\.periodUpdatedAt).max() : newest?.periodUpdatedAt
        }
    }

    /// An IOU and its ledger row agree again, as `DebtLedgerService.follow` and `refresh` leave them.
    private mutating func settleIOUs() {
        // A loan whose IOU was edited to "only recorded" there, while its row was edited here. The row stays, so it is its source.
        for row in rows.records where row.type == TransactionType.loanGiven.rawValue || row.type == TransactionType.borrowed.rawValue {
            if let id = row.debtEntryID, debts[id] != nil, debts[id]?.sourceTransactionID == nil { debts.all[id]?.sourceTransactionID = row.id }
        }
        let shares = Dictionary(grouping: debts.records.filter { $0.sourceTransactionID != nil }, by: \.sourceTransactionID)
        let repayments = Dictionary(grouping: payments.records.filter { $0.transactionID != nil }, by: \.transactionID)
        for row in rows.records {
            let lent = shares[row.id] ?? [], repaid = repayments[row.id] ?? []
            guard row.debtEntryID != nil || !lent.isEmpty || !repaid.isEmpty else { continue }
            let isWholeRow = TransactionType(rawValue: row.type)?.isDebt == true
            for debt in lent {
                debts.all[debt.id]?.fundingAccountID = row.accountID
                debts.all[debt.id]?.dateLent = row.date
                if isWholeRow, lent.count == 1 { debts.all[debt.id]?.principal = row.amount }
            }
            for payment in repaid {
                payments.all[payment.id]?.accountID = row.accountID
                payments.all[payment.id]?.date = row.date
                if isWholeRow, repaid.count == 1 { payments.all[payment.id]?.amount = row.amount }
            }
            let owners = lent.map(\.id) + repaid.compactMap(\.debtID)
            if !isWholeRow || row.debtEntryID == nil, !owners.contains(where: { $0 == row.debtEntryID }) { rows.all[row.id]?.debtEntryID = owners.first }
            let portion = min(lent.reduce(0) { $0 + $1.principal.value } + repaid.reduce(0) { $0 + $1.amount.value }, row.amount.value)
            rows.all[row.id]?.debtPortion = isWholeRow || portion <= 0 ? nil : ExactDecimalString(portion)
        }
        let paid = Dictionary(grouping: payments.records, by: \.debtID).mapValues { $0.reduce(0) { $0 + $1.amount.value } }
        for debt in debts.records { debts.all[debt.id]?.isSettled = debt.isForgiven || max(0, debt.principal.value - (paid[debt.id] ?? 0)) == 0 }
    }

    /// An expense that bought a paused item outweighs a skip on the other device: the money is gone. Without its expense
    /// an item is undecided again, as `LedgerService.delete` leaves it.
    private mutating func settleCoolOffs() {
        /// Unknown kinds come from a newer version, and are left alone.
        func buys(_ row: TransactionDTO) -> Bool { TransactionType(rawValue: row.type)?.isSpending ?? true }
        for row in rows.records where row.coolOffItemID != nil && (coolOffs[row.coolOffItemID] == nil || !buys(row)) { rows.all[row.id]?.coolOffItemID = nil }
        // Deleting an item cleared its expense's link. If a later edit elsewhere kept the item, it is still bought.
        for item in coolOffs.records where item.status == CoolOffStatus.bought.rawValue {
            if let row = rows[item.linkedTransactionID], row.coolOffItemID == nil, buys(row) { rows.all[row.id]?.coolOffItemID = item.id }
        }
        let purchases = Dictionary(grouping: rows.records.filter { $0.coolOffItemID != nil }, by: \.coolOffItemID)
        for item in coolOffs.records {
            let rows = purchases[item.id] ?? [], isBought = item.status == CoolOffStatus.bought.rawValue
            if let row = rows.first(where: { $0.id == item.linkedTransactionID }) ?? rows.first {
                coolOffs.all[item.id]?.status = CoolOffStatus.bought.rawValue
                coolOffs.all[item.id]?.linkedTransactionID = row.id
                if !isBought { coolOffs.all[item.id]?.decidedAt = row.createdAt }
            } else if isBought {
                coolOffs.all[item.id]?.status = CoolOffStatus.cooling.rawValue
                coolOffs.all[item.id]?.linkedTransactionID = nil
                coolOffs.all[item.id]?.decidedAt = nil
            }
        }
    }

    /// Positions always come from the trades, and prices from whoever fetched last.
    private mutating func replayCoins() throws {
        let trades = Dictionary(grouping: rows.records.filter { TransactionType(rawValue: $0.type)?.isCrypto == true }, by: \.coinRecordID)
        let quotes = Dictionary(grouping: mine.ledger.coins + theirs.ledger.coins, by: \.coinID)
        for var coin in coins.records {
            let position: HoldingMath.Position
            do { position = try HoldingMath.replay((trades[coin.id] ?? []).map(HoldingMath.Trade.init)) } catch { throw SyncError.oversold(coin: coin.symbol) }
            coin.quantity = ExactDecimalString(position.quantity)
            coin.averageBuyPriceUSD = ExactDecimalString(position.averageBuyPriceUSD)
            coin.realizedPnLUSD = ExactDecimalString(position.realizedPnLUSD)
            coin.isWatchlistOnly = position.quantity == 0

            func rank(_ quote: CryptoHoldingDTO) -> (Int, Date, String, String) {
                let hasPrice = quote.currentPriceUSD.value > 0
                return (hasPrice ? (quote.isSamplePrice ? 1 : 2) : 0, quote.priceUpdatedAt ?? .distantPast, quote.currentPriceUSD.text, quote.change24hPercent?.text ?? "")
            }
            if let quote = quotes[coin.coinID]?.max(by: { rank($0) < rank($1) }) {
                (coin.currentPriceUSD, coin.change24hPercent) = (quote.currentPriceUSD, quote.change24hPercent)
                (coin.priceUpdatedAt, coin.isSamplePrice) = (quote.priceUpdatedAt, quote.isSamplePrice)
            }
            coins.all[coin.id] = coin
        }
    }
}

// MARK: Comparing versions

private extension SyncRecord {
    var stamp: Date { updatedAt ?? createdAt }
}

/// A record that may point to others.
private protocol LinkedRecord: SyncRecord {
    var links: [UUID?] { get }
    /// Cleared, without counting as an edit, when what it points to is deleted.
    var looseLink: UUID? { get }
}
private extension LinkedRecord {
    var looseLink: UUID? { nil }
}
extension AccountDTO: LinkedRecord { fileprivate var links: [UUID?] { [parentID] } }
extension RecurringBillDTO: LinkedRecord {
    fileprivate var links: [UUID?] { [] }
    fileprivate var looseLink: UUID? { fundingAccountID }
}
extension CryptoHoldingDTO: LinkedRecord { fileprivate var links: [UUID?] { [] } }
extension TransactionDTO: LinkedRecord {
    fileprivate var links: [UUID?] { [accountID, destinationAccountID, coinRecordID, debtEntryID] }
    fileprivate var looseLink: UUID? { billID }
}
extension DebtPersonDTO: LinkedRecord { fileprivate var links: [UUID?] { [] } }
extension DebtEntryDTO: LinkedRecord { fileprivate var links: [UUID?] { [personID, sourceTransactionID] } }
extension DebtPaymentDTO: LinkedRecord { fileprivate var links: [UUID?] { [debtID, transactionID] } }
extension CoolOffItemDTO: LinkedRecord { fileprivate var links: [UUID?] { [linkedTransactionID] } }
extension SavingsGoalDTO: LinkedRecord { fileprivate var links: [UUID?] { [] } }

private extension LinkedRecord {
    func newest(_ other: Self, deletions: [UUID: DeletionDTO]) -> Self {
        if self == other { return self }
        let a = (stamp, changedBy ?? ""), b = (other.stamp, other.changedBy ?? "")
        if a != b { return a > b ? self : other }
        // The same edit. Take the version that still has its link: it is cleared again later if that is gone for good.
        if (looseLink == nil) != (other.looseLink == nil) { return looseLink == nil ? other : self }
        // Or a merge has since pointed one of them away from a copy that was folded into another record.
        func isOutdated(_ record: Self) -> Bool { record.links.contains { $0.map { deletions[$0] != nil } ?? false } }
        if isOutdated(self) != isOutdated(other) { return isOutdated(self) ? other : self }
        return SyncMerge.text(self).lexicographicallyPrecedes(SyncMerge.text(other)) ? self : other
    }
}

private extension SyncMerge {
    /// The same for the same content on every device. Only needed to break a tie.
    static func text(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }
}

private extension DeletionDTO {
    static func newest(_ a: DeletionDTO, _ b: DeletionDTO) -> DeletionDTO { (a.deletedAt, a.deviceID) >= (b.deletedAt, b.deviceID) ? a : b }
    static func inOrder(_ a: DeletionDTO, _ b: DeletionDTO) -> Bool { (a.deletedAt, a.id.uuidString) < (b.deletedAt, b.id.uuidString) }
}

private extension SyncPreferencesDTO {
    var values: SyncPreferencesDTO { SyncPreferencesDTO(payday: payday, safetyBuffer: safetyBuffer, categoryLimits: categoryLimits, countsOwedToYou: countsOwedToYou) }

    /// The newest wins. What it never set is taken from the other one.
    static func merging(_ a: SyncPreferencesDTO, _ b: SyncPreferencesDTO) -> SyncPreferencesDTO {
        func rank(_ value: SyncPreferencesDTO) -> (Date, String, String, String, String, Int) {
            (value.updatedAt ?? .distantPast, value.changedBy ?? "", value.payday ?? "", value.safetyBuffer ?? "", value.categoryLimits ?? "", value.countsOwedToYou ? 1 : 0)
        }
        let (old, new) = rank(a) < rank(b) ? (a, b) : (b, a)
        var result = new
        result.payday = new.payday ?? old.payday
        result.safetyBuffer = new.safetyBuffer ?? old.safetyBuffer
        result.categoryLimits = new.categoryLimits ?? old.categoryLimits
        return result
    }
}

private extension TransactionDTO {
    struct BillPayment: Hashable { var bill: UUID, period: String }
    struct PaymentKey: Hashable { var reference: String, isIncoming: Bool, amount: Decimal }

    var isLinked: Bool { billID != nil || debtEntryID != nil }
    var billPayment: BillPayment? {
        guard let billID, let billPeriodKey else { return nil }
        return BillPayment(bill: billID, period: billPeriodKey)
    }
    /// Equal for two rows that may be the same payment. Nil for a row that never is a copy.
    var paymentKey: PaymentKey? {
        let reference = PaymentReference.canonical(referenceNumber)
        guard !reference.isEmpty, linkID == nil, let type = TransactionType(rawValue: type), !type.isCrypto, type != .adjustment else { return nil }
        return PaymentKey(reference: reference, isIncoming: [.income, .loanRepayment, .borrowed].contains(type), amount: amount.value)
    }
}

private extension HoldingMath.Trade {
    /// The same numbers as `LedgerService` replays.
    init(_ row: TransactionDTO) {
        let quantity = row.assetQuantity?.value ?? 0, rate = row.fxRateUsed?.value ?? 0
        self.init(side: row.type == TransactionType.cryptoBuy.rawValue ? .buy : .sell, quantity: quantity,
                  unitPriceUSD: quantity > 0 && rate > 0 ? row.amount.value / rate / quantity : 0,
                  tokenFee: row.feeCurrency == FeeCurrency.token.rawValue ? row.feeAmount?.value ?? 0 : 0, date: row.date, createdAt: row.createdAt)
    }
}

/// Period keys on their own, without a time zone, so every device counts alike. See `BillSchedule`.
private enum PeriodKey {
    static func fits(_ key: String, _ cycle: BillingCycle) -> Bool {
        switch cycle {
        case .monthly: key.wholeMatch(of: /[0-9]{4}-(0[1-9]|1[0-2])/) != nil
        case .yearly: key.wholeMatch(of: /[0-9]{4}/) != nil
        case .weekly: key.wholeMatch(of: /[0-9]{4}-W[0-9]{2}/) != nil
        }
    }

    static func after(_ key: String, _ cycle: BillingCycle) -> String? {
        guard fits(key, cycle), let year = Int(key.prefix(4)) else { return nil }
        let part = Int(key.suffix(2)) ?? 1
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        let start: DateComponents, step: Calendar.Component
        switch cycle {
        case .monthly: (start, step) = (DateComponents(year: year, month: part, day: 1), .month)
        case .yearly: (start, step) = (DateComponents(year: year, month: 1, day: 1), .year)
        case .weekly: (start, step) = (DateComponents(weekday: 2, weekOfYear: part, yearForWeekOfYear: year), .weekOfYear)
        }
        let next = calendar.date(from: start).flatMap { calendar.date(byAdding: step, value: 1, to: $0) }
        return next.map { BillSchedule(cycle: cycle, dueDay: 1, startDate: $0, timeZone: .gmt).periodKey(for: $0) }.flatMap { $0 > key ? $0 : nil }
    }
}

// MARK: Comparing ledgers

private extension SyncPayload {
    /// What may leave the device, with every record stamped and in order.
    var shared: SyncPayload {
        func tidy<Record: SyncRecord>(_ records: [Record]) -> [Record] {
            records.map { record in
                var record = record
                record.updatedAt = record.stamp
                record.changedBy = record.changedBy ?? ""
                return record
            }.sorted(by: LedgerBackup.oldestFirst)
        }
        var copy = self
        copy.ledger.version = LedgerBackup.currentVersion
        copy.ledger.accounts = tidy(ledger.accounts)
        copy.ledger.bills = tidy(ledger.bills)
        copy.ledger.coins = tidy(ledger.coins)
        copy.ledger.transactions = tidy(ledger.transactions)
        copy.ledger.rates = []
        copy.ledger.debtPeople = tidy(ledger.debtPeople ?? []).map { person in
            var person = person
            person.contactIdentifier = nil
            return person
        }
        copy.ledger.debts = tidy(ledger.debts ?? [])
        copy.ledger.debtPayments = tidy(ledger.debtPayments ?? [])
        copy.ledger.coolOffs = tidy(ledger.coolOffs ?? [])
        copy.ledger.savingsGoals = tidy(ledger.savingsGoals ?? [])
        copy.deletions = deletions.sorted(by: DeletionDTO.inOrder)
        return copy
    }

    /// Equal apart from the moment they were read.
    func isSame(as other: SyncPayload) -> Bool {
        var copy = self
        copy.ledger.createdAt = other.ledger.createdAt
        return copy == other
    }

    /// What a person would miss: not prices, the moment it was read or the memory of deletions.
    var withoutPrices: SyncPayload {
        var copy = self
        copy.ledger.createdAt = .distantPast
        copy.deletions = []
        for index in copy.ledger.coins.indices {
            copy.ledger.coins[index].currentPriceUSD = "0"
            copy.ledger.coins[index].change24hPercent = nil
            copy.ledger.coins[index].priceUpdatedAt = nil
            copy.ledger.coins[index].isSamplePrice = false
        }
        return copy
    }

    /// The same, without which ledger it is and who chose the settings when.
    var contents: SyncPayload {
        var copy = withoutPrices
        copy.ledgerID = Self.noID
        copy.isPristine = false
        copy.ledger.rates = []
        copy.preferences = preferences.values
        return copy
    }
    private static let noID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}

private extension SyncMergeReport {
    /// What the merge changed on this device.
    mutating func count(from old: LedgerBackup, to new: LedgerBackup, duplicates: Set<UUID>) {
        /// Ids that are new, different and gone.
        func differences<Record: SyncRecord>(_ old: [Record], _ new: [Record], _ content: (Record) -> Record = { $0.unstamped }) -> (added: Set<UUID>, changed: Set<UUID>, removed: Set<UUID>) {
            let before = Dictionary(old.map { ($0.id, content($0)) }, uniquingKeysWith: { first, _ in first })
            let after = Dictionary(new.map { ($0.id, content($0)) }, uniquingKeysWith: { first, _ in first })
            return (Set(after.keys.filter { before[$0] == nil }), Set(after.keys.filter { id in before[id].map { $0 != after[id] } ?? false }),
                    Set(before.keys.filter { after[$0] == nil }))
        }
        var (added, changed, removed) = differences(old.transactions, new.transactions)

        // A row that made way for its other copy is one duplicate less, not one entry removed and another added.
        // That may have been decided on the other device, so look for the copy as well.
        let byBill = Dictionary(new.transactions.compactMap { row in row.billPayment.map { ($0, row.id) } }, uniquingKeysWith: { first, _ in first })
        let byPayment = Dictionary(new.transactions.compactMap { row in row.paymentKey.map { ($0, row.id) } }, uniquingKeysWith: { first, _ in first })
        var combined = duplicates
        for row in old.transactions where removed.contains(row.id) {
            guard let copy = row.billPayment.flatMap({ byBill[$0] }) ?? row.paymentKey.flatMap({ byPayment[$0] }) else { continue }
            combined.insert(row.id)
            added.remove(copy)
        }
        removed.subtract(combined)
        removedDuplicates = combined.count
        addedTransactions = added.count
        changedTransactions = changed.count + removed.count

        let accounts = differences(old.accounts, new.accounts)
        updatedAccounts = accounts.added.count + accounts.changed.count + accounts.removed.count

        let arrived = new.transactions.filter { added.contains($0.id) && $0.billID != nil }
        let paid = Set(arrived.map(\.billID))
        let periods = Dictionary(old.bills.map { ($0.id, $0.lastLoggedPeriodKey) }, uniquingKeysWith: { first, _ in first })
        // A payment also moves its bill's period. That is one change, not two.
        let bills = differences(old.bills, new.bills) { bill in
            var bill = bill.unstamped
            bill.periodUpdatedAt = nil
            if paid.contains(bill.id) { bill.lastLoggedPeriodKey = periods[bill.id] ?? nil }
            return bill
        }
        mergedBills = bills.added.count + bills.changed.count + bills.removed.count + arrived.count

        let people = differences(old.debtPeople ?? [], new.debtPeople ?? [])
        // Settled follows from a payment, which is counted already.
        let debts = differences(old.debts ?? [], new.debts ?? []) { debt in
            var debt = debt.unstamped
            debt.isSettled = false
            return debt
        }
        let payments = differences(old.debtPayments ?? [], new.debtPayments ?? [])
        mergedIOUs = [people, debts, payments].reduce(0) { $0 + $1.added.count + $1.changed.count + $1.removed.count }
        let coolOffs = differences(old.coolOffs ?? [], new.coolOffs ?? [])
        mergedCoolOffs = coolOffs.added.count + coolOffs.changed.count + coolOffs.removed.count
        let goals = differences(old.savingsGoals ?? [], new.savingsGoals ?? [])
        mergedGoals = goals.added.count + goals.changed.count + goals.removed.count
    }
}
