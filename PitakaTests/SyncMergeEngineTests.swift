import Foundation
import SwiftData
import Testing
@testable import Pitaka

private typealias Row = Pitaka.Transaction

/// Two devices, each with its own store, settings and backup folder. Every expected number is worked out by hand.
@MainActor
@Suite("Sync merge")
struct SyncMergeEngineTests {
    // MARK: Exact amounts

    @Test("Amounts travel as text and come back digit for digit", arguments: ["12345.67", "0.00451234", "0.123456789012345678", "-0.01"])
    func exactDecimals(text: String) throws {
        let amount = try #require(Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")))
        let json = try JSONEncoder().encode([ExactDecimalString(amount)])
        #expect(String(decoding: json, as: UTF8.self) == "[\"\(text)\"]")
        #expect(try JSONDecoder().decode([ExactDecimalString].self, from: json).first?.value == amount)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([ExactDecimalString].self, from: Data("[\(text)]".utf8)) }
    }

    @Test("Coins bought on both devices add up, to the last of 18 decimals")
    func coinQuantities() async throws {
        let (phone, mac) = try await pair()
        try phone.ledger.watch(coinID: "testcoin", symbol: "TST", name: "Testcoin")
        try await syncBothWays(phone, mac)
        for (device, quantity) in [(phone, "0.123456789012345678"), (mac, "0.00451234")] {
            let coin = try #require(try device.all(AssetHolding.self).first)
            try device.ledger.save(TransactionDraft(type: .cryptoBuy, amount: 600, account: device.account("Maya"), asset: coin,
                                                    assetQuantity: Decimal(string: quantity), fxRateUsed: 60, marketFXRate: 60))
        }
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            #expect(try device.all(AssetHolding.self).map(\.quantity) == [Decimal(string: "0.127969129012345678")])
            #expect(try device.balance("Maya") == 8_800)
        }
    }

    // MARK: Changes from both sides

    @Test("Offline entries on both devices reach the other one")
    func offlineEdits() async throws {
        let (phone, mac) = try await pair()
        // Held before the sync, as a screen that is open does.
        let live = try [phone, mac].flatMap { [try $0.account("Maya"), try $0.account("Landbank")] }
        #expect(live.map(\.balance) == [10_000, 10_000, 10_000, 10_000])
        try phone.spend(150, from: "Maya")
        try mac.spend(500, from: "Landbank")

        // Not `syncBothWays`: what it reads afterwards would refresh a stale screen.
        let onMac = try await send(phone, mac), onPhone = try await send(mac, phone)
        #expect(live.map(\.balance) == [9_850, 9_500, 9_850, 9_500])
        #expect(onMac.addedTransactions == 1 && onPhone.addedTransactions == 1)
        for device in [phone, mac] { #expect(try device.amounts() == [150, 500]) }
    }

    @Test("An edit wins over a version stamped by a clock that runs a year ahead")
    func clockAhead() async throws {
        let (phone, mac) = try await pair()
        for amount in [100, 200] as [Decimal] {
            let row = try mac.spend(amount, from: "Maya")
            row.updatedAt = .now.addingTimeInterval(365 * 86_400)
        }
        try mac.context.save()
        try await syncBothWays(mac, phone)

        try phone.edit(try phone.row(100), to: 130)
        try phone.ledger.delete(try phone.row(200))
        try await syncBothWays(mac, phone)
        for device in [phone, mac] {
            #expect(try device.amounts() == [130])
            #expect(try device.balance("Maya") == 9_870)
        }
    }

    // MARK: Duplicates

    @Test("One payment logged on both devices counts once, however its reference is spelled")
    func sameReference() async throws {
        let (phone, mac) = try await pair()
        try phone.spend(150, from: "Maya", reference: "REF 1234 5678")
        try mac.spend(150, from: "Maya", reference: "ref-12345678")
        let (onMac, _) = try await syncBothWays(phone, mac)
        #expect(onMac.removedDuplicates == 1 && onMac.addedTransactions == 0)
        for device in [phone, mac] {
            #expect(try device.amounts() == [150])
            #expect(try device.balance("Maya") == 9_850)
        }
    }

    @Test("The same reference with another amount is another payment")
    func sameReferenceOtherAmount() async throws {
        let (phone, mac) = try await pair()
        try phone.spend(150, from: "Maya", reference: "REF 1234 5678")
        try mac.spend(151, from: "Maya", reference: "REF 1234 5678")
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            #expect(try device.amounts() == [150, 151])
            #expect(try device.balance("Maya") == 9_699)
        }
    }

    @Test("The same reference a month apart is another payment")
    func sameReferenceMonthly() async throws {
        let (phone, mac) = try await pair()
        try phone.ledger.save(TransactionDraft(type: .expense, amount: 700, date: .now.addingTimeInterval(-35 * 86_400), account: phone.account("Maya"), referenceNumber: "77001"))
        try mac.spend(700, from: "Landbank", reference: "77001")
        try await syncBothWays(phone, mac)
        #expect(try mac.amounts() == [700, 700])
        #expect(try mac.balance("Maya") == 9_300 && phone.balance("Landbank") == 9_300)
    }

    @Test("A form left open while its account or bill was synced away says so, and saves nothing")
    func removedMeanwhile() async throws {
        let phone = try SyncDevice(), mac = try SyncDevice()
        try phone.addAccounts()
        try mac.addAccounts()
        try phone.spend(1, from: "Maya")
        try mac.spend(2, from: "Maya")
        let account = try mac.account("Cash")
        var draft = BillDraft()
        (draft.name, draft.amount) = ("Water", 300)
        try mac.ledger.save(draft)
        let bill = try #require(try mac.all(RecurringBill.self).first)
        try await send(phone, mac, choice: .keepTheirs)
        #expect(throws: LedgerError.changedMeanwhile) { try mac.ledger.save(TransactionDraft(type: .expense, amount: 9, account: account)) }
        #expect(throws: LedgerError.changedMeanwhile) { try mac.ledger.save(draft, editing: bill) }
        #expect(try mac.amounts() == [1])
    }

    @Test("A bill paid on both devices for one period is paid once")
    func sameBillPeriod() async throws {
        let (phone, mac) = try await pair()
        let lastMonth = try #require(Calendar.current.date(byAdding: .month, value: -1, to: .now))
        try phone.ledger.save(BillDraft(name: "Internet", amount: 549, dueDay: 1, startDate: lastMonth, fundingAccount: try phone.account("Maya")))
        try await syncBothWays(phone, mac)
        let due = try #require(try phone.all(RecurringBill.self).first?.unpaidOccurrences(through: .now).first)
        for device in [phone, mac] { try device.ledger.log(try #require(try device.all(RecurringBill.self).first), for: due, rate: nil) }

        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            #expect(try device.all(Row.self).map(\.billPeriodKey) == [due.periodKey])
            #expect(try device.all(RecurringBill.self).first?.lastLoggedPeriodKey == due.periodKey)
            #expect(try device.balance("Maya") == 9_451)
        }
    }

    // MARK: Deletions

    @Test("A deleted entry gives its money back on both devices and stays deleted")
    func deletion() async throws {
        let (phone, mac) = try await pair()
        try phone.spend(150, from: "Maya")
        try phone.spend(40, from: "Maya")
        try await syncBothWays(phone, mac)
        let maya = try mac.account("Maya")
        #expect(maya.balance == 9_810)

        try phone.ledger.delete(try phone.row(150))
        // The device that still has the entry goes first, which is when it could bring it back.
        #expect(try await send(mac, phone).changedNothing)
        #expect(try await send(phone, mac).changedTransactions == 1)
        // The open screen follows, before anything is fetched again.
        #expect(maya.balance == 9_960 && maya.transactions.count == 1)
        for (from, to) in [(phone, mac), (mac, phone), (mac, phone), (phone, mac)] { #expect(try await send(from, to).changedNothing) }
        #expect(try mac.ledgerNow() == phone.ledgerNow())
        #expect(try mac.balance("Maya") == 9_960)
        #expect(try phone.balance("Maya") == 9_960)
        #expect(try phone.amounts() == [40] && mac.amounts() == [40])
    }

    @Test("The later of an edit and a deletion wins")
    func deletionAgainstEdit() async throws {
        let (phone, mac) = try await pair()
        try phone.spend(100, from: "Maya")
        try phone.spend(200, from: "Maya")
        try await syncBothWays(phone, mac)

        try phone.ledger.delete(try phone.row(100))
        try mac.edit(try mac.row(100), to: 110)
        try mac.edit(try mac.row(200), to: 220)
        try phone.ledger.delete(try phone.row(200))
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            #expect(try device.amounts() == [110])
            #expect(try device.balance("Maya") == 9_890)
        }
    }

    // MARK: Damage and backups

    @Test("Damaged data changes nothing and makes no backup")
    func damaged() async throws {
        let (phone, mac) = try await pair()
        await mac.engine.deleteBackups()
        try mac.spend(30, from: "Landbank")
        try phone.spend(150, from: "Maya", note: "marker")
        let before = try mac.ledgerNow(), good = try await phone.engine.makeEnvelope(lastKnownPeerSyncAt: nil)

        // Still readable, so only the checksum can tell.
        var changedPayload = good
        let text = String(decoding: good.payload, as: UTF8.self)
        changedPayload.payload = Data(text.replacingOccurrences(of: "\"150\"", with: "\"950\"").utf8)
        #expect(changedPayload.payload != good.payload)
        #expect(throws: Never.self) { try JSONDecoder().decode(SyncPayload.self, from: changedPayload.payload) }
        var changedChecksum = good
        changedChecksum.payloadChecksum = String(repeating: "0", count: 64)
        for damaged in [changedPayload, changedChecksum] {
            await #expect(throws: SyncError.corrupted) { try await mac.engine.merge(damaged, choice: nil) }
        }
        let packed = try good.compressed()
        #expect(throws: SyncError.corrupted) { try SyncEnvelope(compressed: packed.prefix(packed.count / 2)) }

        #expect(try mac.ledgerNow() == before)
        #expect(mac.backups.isEmpty)
        #expect(await mac.engine.latestBackupDate() == nil)
        // The undamaged one is accepted.
        #expect(try await mac.engine.merge(good, choice: nil).addedTransactions == 1)
    }

    @Test("Restoring brings back the exact ledger from before the last sync, and five backups are kept")
    func backups() async throws {
        let (phone, mac) = try await pair()
        try mac.spend(30, from: "Landbank", note: "only here")
        var before = try mac.ledgerNow()
        for amount in 1...7 {
            try phone.spend(Decimal(amount), from: "Maya")
            before = try mac.ledgerNow()
            _ = try await send(phone, mac)
        }
        #expect(mac.backups.count == 5)
        #expect(try mac.balance("Maya") == 9_972)

        try await mac.engine.restoreLatestBackup()
        #expect(try mac.ledgerNow() == before)
        // Without the last entry, of 7.
        #expect(try mac.balance("Maya") == 9_979 && mac.balance("Landbank") == 9_970)
        #expect(mac.backups.count == 5)
        await #expect(throws: SyncError.separateLedgers) { try await send(phone, mac) }
    }

    // MARK: First sync

    @Test("A device with only starter accounts takes over the other ledger", arguments: [true, false])
    func untouchedDevice(untouchedSendsFirst: Bool) async throws {
        let used = try SyncDevice(seeded: true), fresh = try SyncDevice(seeded: true)
        let account = try #require(try used.all(Account.self).first { !$0.isContainer })
        try used.ledger.save(TransactionDraft(type: .income, amount: 1_000, account: account))
        let accounts = Set(try used.all(Account.self).map(\.id))

        if untouchedSendsFirst { try await syncBothWays(fresh, used) } else { try await syncBothWays(used, fresh) }
        for device in [used, fresh] {
            let all = try device.all(Account.self)
            #expect(all.count == accounts.count && Set(all.map(\.id)) == accounts)
            #expect(all.first { $0.id == account.id }?.balance == 1_000)
            #expect(try device.amounts() == [1_000])
        }
    }

    @Test("A ledger from before syncing, with an own bill but no entries, is not replaced without asking")
    func usedBeforeSyncing() async throws {
        let phone = try SyncDevice(), mac = try SyncDevice(seeded: true)
        try phone.addAccounts()
        try phone.spend(1, from: "Maya")
        mac.context.insert(RecurringBill(name: "Water", category: .subscription, amount: 300, dueDay: 5, startDate: .now))
        try mac.context.save()
        await #expect(throws: SyncError.separateLedgers) { try await send(phone, mac) }
    }

    @Test("Two used ledgers are never mixed: one is chosen", arguments: [LedgerChoice.keepMine, .keepTheirs])
    func separateLedgers(choice: LedgerChoice) async throws {
        let phone = try SyncDevice(), mac = try SyncDevice()
        try phone.addAccounts()
        try mac.addAccounts()
        try phone.spend(1, from: "Maya")
        try mac.spend(2, from: "Maya")
        let before = try (phone.ledgerNow(), mac.ledgerNow())
        await #expect(throws: SyncError.separateLedgers) { try await send(phone, mac) }
        await #expect(throws: SyncError.separateLedgers) { try await send(mac, phone) }
        #expect(try phone.ledgerNow() == before.0 && mac.ledgerNow() == before.1)
        #expect(phone.backups.isEmpty && mac.backups.isEmpty)

        // The choice as the Mac sees it.
        #expect(try await send(phone, mac, choice: choice).replacedLedger == (choice == .keepTheirs))
        #expect(try await send(mac, phone, choice: choice.fromTheOtherSide).replacedLedger == (choice == .keepMine))
        for device in [phone, mac] {
            #expect(try device.amounts() == [choice == .keepMine ? 2 : 1])
            #expect(try device.all(Account.self).count == 3)
        }
        // The one that made way can still be brought back after later syncs have made newer backups.
        try phone.spend(5, from: "Cash")
        try await syncBothWays(phone, mac)
        try mac.spend(6, from: "Cash")
        try await syncBothWays(phone, mac)
        let (loser, winner, given) = choice == .keepTheirs ? (mac, phone, before.1) : (phone, mac, before.0)
        #expect(await winner.engine.givenUpLedgerDate() == nil)
        #expect(await loser.engine.givenUpLedgerDate() != nil)
        try await loser.engine.restoreGivenUpLedger()
        #expect(try loser.ledgerNow() == given)
    }

    // MARK: IOUs

    @Test("Part payments made on both devices all count, and settle the IOU together")
    func partPayments() async throws {
        let (phone, mac) = try await pair()
        try phone.debts.save(DebtDraft(personName: "Juan", amount: 500, account: try phone.account("Maya")))
        try await syncBothWays(phone, mac)

        func repay(_ amount: Decimal, to account: String, on device: SyncDevice) throws {
            try device.debts.repay(try #require(try device.all(DebtEntry.self).first), amount: amount, account: try device.account(account))
        }
        try repay(200, to: "Maya", on: phone)
        try repay(100, to: "Landbank", on: mac)
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            let debt = try #require(try device.all(DebtEntry.self).first)
            #expect(debt.payments.count == 2 && debt.remainingAmount == 200 && !debt.isSettled)
            #expect(try device.balance("Maya") == 9_700 && device.balance("Landbank") == 10_100)
        }

        // Neither of these settles it alone.
        try repay(150, to: "Maya", on: phone)
        try repay(50, to: "Landbank", on: mac)
        try await syncBothWays(mac, phone)
        for device in [phone, mac] {
            let debt = try #require(try device.all(DebtEntry.self).first)
            #expect(debt.payments.count == 4 && debt.remainingAmount == 0 && debt.isSettled)
            #expect(try device.balance("Maya") == 9_850 && device.balance("Landbank") == 10_150)
        }
    }

    // MARK: Any order

    /// Adds, edits and deletes at random. For each entry the last thing done to it, on either device, must be what remains.
    @Test("Random changes end in the same, right ledger on both devices", arguments: 1...6 as ClosedRange<UInt64>)
    func randomChanges(seed: UInt64) async throws {
        var random = SeededGenerator(state: seed)
        let (phone, mac) = try await pair()
        var expected: [UUID: (account: String, amount: Decimal)] = [:], amount: Decimal = 0

        for round in 1...4 {
            for _ in 0..<12 {
                let device = Bool.random(using: &random) ? phone : mac
                let rows = try device.all(Row.self).sorted { $0.amount < $1.amount }
                // Every amount is new, so an edit always changes something.
                amount += 1
                switch (Int.random(in: 0..<4, using: &random), rows.randomElement(using: &random)) {
                case let (2, row?):
                    let account = try #require(row.account?.name)
                    try device.edit(row, to: amount)
                    expected[row.id] = (account, amount)
                case let (3, row?):
                    expected[row.id] = nil
                    try device.ledger.delete(row)
                default:
                    let account = ["Cash", "Maya", "Landbank"].randomElement(using: &random)!
                    expected[try device.spend(amount, from: account).id] = (account, amount)
                }
            }
            if Bool.random(using: &random) { try await syncBothWays(phone, mac) } else { try await syncBothWays(mac, phone) }
            for device in [phone, mac] {
                #expect(try device.amounts() == expected.values.map(\.amount).sorted(), "seed \(seed), round \(round)")
                for name in ["Cash", "Maya", "Landbank"] {
                    let spent = expected.values.filter { $0.account == name }.reduce(0) { $0 + $1.amount }
                    #expect(try device.balance(name) == 10_000 - spent, "\(name), seed \(seed), round \(round)")
                }
            }
        }
    }

    // MARK: Settings

    @Test("Category limits reach the other device, and the newest choice wins")
    func categoryLimits() async throws {
        let (phone, mac) = try await pair()
        phone.limits["food"] = Decimal(string: "2000.05")
        try await syncBothWays(phone, mac)
        #expect(mac.limits["food"] == Decimal(string: "2000.05"))

        // Chosen on both before they meet. The Mac's is later, whichever one sends first.
        phone.limits["food"] = 2500
        _ = try await phone.engine.makeEnvelope(lastKnownPeerSyncAt: nil)
        mac.limits["food"] = 3000
        mac.limits["fun"] = 800
        try await syncBothWays(mac, phone)
        for device in [phone, mac] { #expect(device.limits["food"] == 3000 && device.limits["fun"] == 800) }

        // A limit taken away stays away. Another setting changed on the other device leaves the limits alone.
        phone.limits["food"] = nil
        try await syncBothWays(mac, phone)
        mac.settings.set("500", forKey: SafeToSpendCalculator.bufferKey)
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            #expect(device.limits["food"] == nil && device.limits["fun"] == 800)
            #expect(device.settings.string(forKey: SafeToSpendCalculator.bufferKey) == "500")
        }
    }

    // MARK: Helpers

    /// Two devices that share a ledger with three accounts of 10,000 each.
    private func pair() async throws -> (phone: SyncDevice, mac: SyncDevice) {
        let phone = try SyncDevice(), mac = try SyncDevice(seeded: true)
        try phone.addAccounts()
        try await syncBothWays(phone, mac)
        return (phone, mac)
    }

    /// Packed and unpacked, as on the way between two devices.
    @discardableResult
    private func send(_ from: SyncDevice, _ to: SyncDevice, choice: LedgerChoice? = nil) async throws -> SyncMergeReport {
        let packed = try await from.engine.makeEnvelope(lastKnownPeerSyncAt: nil).compressed()
        return try await to.engine.merge(SyncEnvelope(compressed: packed), choice: choice)
    }

    /// One sync: there and back. Both ledgers must then be the same, record for record.
    @discardableResult
    private func syncBothWays(_ first: SyncDevice, _ second: SyncDevice) async throws -> (onSecond: SyncMergeReport, onFirst: SyncMergeReport) {
        let reports = (onSecond: try await send(first, second), onFirst: try await send(second, first))
        #expect(try first.ledgerNow() == second.ledgerNow())
        return reports
    }
}

/// Keeps its container alive for as long as its models are in use.
@MainActor
final class SyncDevice {
    let engine: SyncMergeEngine
    private let container: ModelContainer
    private let folder = URL.temporaryDirectory.appending(path: "SyncMergeEngineTests-\(UUID().uuidString)")
    private let suite = "SyncMergeEngineTests-\(UUID().uuidString)"

    init(seeded: Bool = false) throws {
        container = try AppStore.makeContainer(inMemory: true)
        engine = SyncMergeEngine(modelContainer: container, backupFolder: folder, settingsSuite: suite, deviceID: UUID().uuidString)
        if seeded { try SeedData.installIfNeeded(in: container.mainContext) }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    var settings: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }
    var limits: CategoryLimits {
        get { settings.string(forKey: CategoryLimits.storageKey).flatMap(CategoryLimits.init) ?? CategoryLimits() }
        set { settings.set(newValue.rawValue, forKey: CategoryLimits.storageKey) }
    }

    var context: ModelContext { container.mainContext }
    var ledger: LedgerService { LedgerService(context: context) }
    var debts: DebtLedgerService { DebtLedgerService(context: context) }
    var backups: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    func addAccounts() throws {
        for (name, kind) in [("Cash", AccountKind.cash), ("Maya", .eWallet), ("Landbank", .bank)] {
            try ledger.addAccount(name: name, kind: kind, openingBalance: 10_000)
        }
    }

    @discardableResult
    func spend(_ amount: Decimal, from name: String, note: String = "", reference: String = "") throws -> Pitaka.Transaction {
        try ledger.save(TransactionDraft(type: .expense, amount: amount, account: account(name), note: note, referenceNumber: reference))
    }
    func edit(_ row: Pitaka.Transaction, to amount: Decimal) throws {
        try ledger.save(TransactionDraft(type: row.type, amount: amount, date: row.date, account: row.account, note: row.note), editing: row)
    }

    func all<Model: PersistentModel>(_ type: Model.Type) throws -> [Model] { try context.fetch(FetchDescriptor<Model>()) }
    func account(_ name: String) throws -> Account { try #require(try all(Account.self).first { $0.name == name }) }
    func row(_ amount: Decimal) throws -> Pitaka.Transaction { try #require(try all(Row.self).first { $0.amount == amount }) }
    func balance(_ name: String) throws -> Decimal { try account(name).balance }
    func amounts() throws -> [Decimal] { try all(Row.self).map(\.amount).sorted() }

    /// Every record, apart from the moment it was read.
    func ledgerNow() throws -> LedgerBackup {
        var backup = try LedgerBackup(of: context)
        backup.createdAt = .distantPast
        return backup
    }
}

/// SplitMix64: the same numbers on every run.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
