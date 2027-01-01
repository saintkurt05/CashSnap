import CoreData
import Foundation
import SwiftData
import Testing
@testable import Pitaka

private let manila: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Manila")!; return c }()
private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 9) -> Date { manila.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

@MainActor
@Suite("Savings goals")
struct SavingsGoalTests {
    private let now = date(2027, 1, 2)
    private var calculator: SafeToSpendCalculator { SafeToSpendCalculator(payday: .flexible(through: date(2027, 1, 31)), calendar: manila) }

    private func service(_ f: Fixture) -> SavingsGoalService { SavingsGoalService(context: f.context) }
    private func goals(_ context: ModelContext) throws -> [SavingsGoal] { try context.fetch(FetchDescriptor<SavingsGoal>()) }
    private func ledger(_ amount: Decimal) throws -> Fixture {
        let f = try Fixture()
        try f.ledger.reconcile(try f.account("Cash"), actualBalance: amount, date: now)
        return f
    }

    // MARK: Rules

    @Test func refusesWhatMakesNoSense() throws {
        let f = try Fixture(), service = service(f)
        #expect(throws: SavingsGoalError.nameRequired) { try service.create(name: "  ", target: 100) }
        #expect(throws: SavingsGoalError.targetRequired) { try service.create(name: "Trip", target: 0) }
        let goal = try service.create(name: " Trip ", target: 100)
        #expect(goal.name == "Trip" && goal.setAside == 0)
        for amount in [0, -5] as [Decimal] {
            #expect(throws: SavingsGoalError.amountRequired) { try service.setAside(amount, for: goal) }
            #expect(throws: SavingsGoalError.amountRequired) { try service.takeBack(amount, from: goal) }
        }
        try service.setAside(d("40.25"), for: goal)
        #expect(throws: SavingsGoalError.moreThanSetAside) { try service.takeBack(d("40.26"), from: goal) }
        #expect(throws: SavingsGoalError.targetRequired) { try service.update(goal, name: "Trip", target: -1) }
        #expect(goal.setAside == d("40.25") && goal.target == 100 && !f.context.hasChanges)
        try service.takeBack(d("40.25"), from: goal)
        #expect(goal.setAside == 0)
        try service.delete(goal)
        #expect(throws: SavingsGoalError.changedMeanwhile) { try service.setAside(1, for: goal) }
        #expect(try goals(f.context).isEmpty)
    }

    @Test func goesPastItsTarget() throws {
        let f = try Fixture(), goal = try service(f).create(name: "Trip", target: 300)
        try service(f).setAside(d("299.99"), for: goal)
        #expect(!goal.isReached && goal.remaining == d("0.01"))
        try service(f).setAside(d("0.01"), for: goal)
        #expect(goal.isReached && goal.progress == 1)
        try service(f).setAside(200, for: goal)
        #expect(goal.isReached && goal.remaining == 0 && goal.progress == 1 && goal.setAside == 500)
    }

    @Test func movesNoMoney() throws {
        let f = try ledger(1_000), rows = try f.context.fetchCount(FetchDescriptor<Pitaka.Transaction>())
        let goal = try service(f).create(name: "Trip", target: 5_000)
        try service(f).setAside(400, for: goal)
        let accounts = try f.context.fetch(FetchDescriptor<Account>())
        #expect(accounts.spendableTotal == 1_000 && accounts.reduce(0) { $0 + $1.balance } == 1_000)
        #expect(try f.context.fetchCount(FetchDescriptor<Pitaka.Transaction>()) == rows)
    }

    @Test func aChangeIsStampedAndADeletionRemembered() throws {
        let f = try Fixture(), goal = try service(f).create(name: "Trip", target: 100)
        #expect(goal.lastModifiedByDeviceID == DeviceIdentity.id)
        let first = goal.updatedAt, id = goal.id
        // Touched but the same, so not an edit.
        try service(f).update(goal, name: "Trip", target: 100)
        #expect(goal.updatedAt == first)
        try service(f).setAside(5, for: goal)
        #expect(goal.updatedAt > first)
        try service(f).delete(goal)
        let gone = try #require(try f.context.fetch(FetchDescriptor<DeletedRecord>()).first { $0.id == id })
        #expect(gone.kind == .savingsGoal)
    }

    // MARK: Safe to spend

    @Test func stopsCountingEverywhereAlike() throws {
        let f = try ledger(10_000)
        let goal = try service(f).create(name: "Trip", target: 50_000)
        let accounts = try f.context.fetch(FetchDescriptor<Account>())
        let rent = RecurringBill(name: "Rent", category: .rent, amount: 2_000, dueDay: 20, startDate: now)
        f.context.insert(rent)
        try service(f).setAside(3_500, for: goal)
        var calculator = calculator
        calculator.buffer = 500
        calculator.setAside = try goals(f.context).setAsideTotal

        let safe = calculator.snapshot(accounts: accounts, bills: [rent], rate: nil, now: now)
        #expect(safe.setAside == 3_500 && safe.buffer == 500 && safe.spendablePool == 10_000 && safe.safePool == 4_000)
        #expect(safe.simulatePurchase(1_000).safePool == 3_000)
        let forecast = calculator.forecast(accounts: accounts, bills: [rent], people: [], rate: nil, now: now)
        #expect(forecast.pool == 6_000)
        // 300 a day runs out on the 21st day: 20 days take 6,000, and rent comes on the 19th of them.
        for daily in [0, 100, 222, 300, 6_001] as [Decimal] {
            let short = forecast.timeline(spending: daily, through: date(2027, 3, 31)).firstShortDay?.date
            switch forecast.outcome(spending: daily) {
            case let .lasts(through, _, _): #expect(short == nil ? through >= date(2027, 3, 31, 0) : short == manila.date(byAdding: .day, value: 1, to: through))
            case .notEvenToday: #expect(short == manila.startOfDay(for: now))
            case .beyond: #expect(short == nil)
            }
        }
        calculator.setAside = -50
        #expect(calculator.snapshot(accounts: accounts, bills: [], rate: nil, now: now).setAside == 0)
    }

    /// Cash of 3,000 and rent of `rent`.
    @Test(arguments: [
        (Decimal(1_000), Decimal(0), Decimal(2_500), SafeToSpendSnapshot.Shortage.goals, Decimal(500)),
        // Short by 200 of the buffer already, so taking back all 100 wouldn't be enough.
        (2_700, 500, 100, .buffer, 300), (3_200, 0, 100, .bills, 300), (3_000, 0, 100, .goals, 100)
    ])
    func saysWhenGoalsAreWhatIsShort(rent: Decimal, buffer: Decimal, setAside: Decimal, shortage: SafeToSpendSnapshot.Shortage, short: Decimal) throws {
        let f = try ledger(3_000), bill = RecurringBill(name: "Rent", category: .rent, amount: rent, dueDay: 20, startDate: now)
        f.context.insert(bill)
        var calculator = calculator
        (calculator.buffer, calculator.setAside) = (buffer, setAside)
        let safe = calculator.snapshot(accounts: try f.context.fetch(FetchDescriptor<Account>()), bills: [bill], rate: nil, now: now)
        #expect(safe.shortage == shortage && safe.shortfall == short)
        let words = SafeToSpendPaceLine.words(for: safe, isHidden: false).rest, amount = Format.moneyWhole(short)
        let expected = switch shortage {
        case .goals: "\(amount) too much set aside for goals"
        case .buffer: "\(amount) short of your buffer and goals"
        default: "\(amount) needed for upcoming bills and goals"
        }
        #expect(words == " • \(expected)")
    }

    @Test func theWidgetAgrees() throws {
        let f = try ledger(9_000), name = "SavingsGoalTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("flexible-2027-1-31", forKey: PaydaySchedule.storageKey)
        let goal = try service(f).create(name: "Trip", target: 50_000)
        try service(f).setAside(3_000, for: goal)
        func figures() throws -> SafeToSpendGlance { try WidgetUpdater.glance(from: f.context, defaults: defaults, now: now, calendar: .current) }
        func known(_ pool: String, _ note: String) -> SafeToSpendGlance {
            let end = PaydaySchedule.flexible(through: Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 31))!).nextPayday(after: now)
            return .known(.init(pool: pool, end: end, currencyCode: AppDefaults.baseCurrencyCode, shortNote: note))
        }
        #expect(try figures() == known("6000", ""))
        try service(f).setAside(6_500, for: goal)
        #expect(try figures() == known("-500", "too much set aside for goals"))
        try service(f).delete(goal)
        #expect(try figures() == known("9000", ""))
    }

    // MARK: Backup and older stores

    @Test func aBackupBringsGoalsBack() throws {
        let f = try Fixture(), goal = try service(f).create(name: "Trip", target: d("50000.123456789012345678"))
        try service(f).setAside(d("0.1"), for: goal)
        let backup = try LedgerBackup(of: f.context, now: now)
        #expect(backup.version == 6 && backup.contents.contains("1 savings goal"))

        let other = try Fixture()
        try service(other).create(name: "In the way", target: 1)
        try LedgerBackup.read(backup.encoded()).restore(into: other.context)
        #expect(try LedgerBackup(of: other.context, now: now) == backup)

        try SeedData.eraseEverything(in: other.context)
        #expect(try goals(other.context).isEmpty)
    }

    @Test func aVersion5BackupStillOpens() throws {
        let f = try ledger(700)
        var json = try #require(try JSONSerialization.jsonObject(with: LedgerBackup(of: f.context).encoded()) as? [String: Any])
        json["version"] = 5
        json["savingsGoals"] = nil
        let other = try Fixture()
        try service(other).create(name: "In the way", target: 1)
        try LedgerBackup.read(JSONSerialization.data(withJSONObject: json)).restore(into: other.context)
        #expect(try goals(other.context).isEmpty && other.account("Cash").balance == 700)
    }

    /// Core Data takes a real store back to the model without goals. That leaves the same tables and model hashes an older version wrote.
    @Test func aStoreFromBeforeGoalsOpensInPlace() throws {
        // Left behind, because SQLite can still have a store open after its container is let go.
        let url = URL.temporaryDirectory.appending(path: "SavingsGoalTests-\(UUID().uuidString).store"), before: LedgerBackup
        do {
            let container = try AppStore.makeContainer(url: url)
            try SeedData.installIfNeeded(in: container.mainContext)
            try LedgerService(context: container.mainContext).addAccount(name: "Jar", kind: .cash, openingBalance: d("12.34"))
            before = try LedgerBackup(of: container.mainContext, now: now)
        }
        let old = try #require(NSManagedObjectModel.makeManagedObjectModel(for: PitakaSchemaV1.models)?.mutableCopy() as? NSManagedObjectModel)
        old.entities.removeAll { $0.name == "SavingsGoal" }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: old)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: [
            NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true, NSPersistentHistoryTrackingKey: true
        ])
        try coordinator.remove(store)
        func hashes() throws -> [String: Data] {
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: url)
            return try #require(metadata[NSStoreModelVersionHashesKey] as? [String: Data])
        }
        let oldHashes = try hashes()
        try #require(oldHashes["SavingsGoal"] == nil && oldHashes["Account"] != nil)

        let container = try AppStore.makeContainer(url: url), newHashes = try hashes()
        // Nothing but the new table.
        #expect(newHashes.filter { $0.key != "SavingsGoal" } == oldHashes && newHashes["SavingsGoal"] != nil)
        #expect(try LedgerBackup(of: container.mainContext, now: now) == before)
        try SavingsGoalService(context: container.mainContext).create(name: "Trip", target: 100)
        #expect(try goals(container.mainContext).map(\.name) == ["Trip"])
    }

    // MARK: Sync

    @Test func goalsFromBothDevicesMeet() async throws {
        let (phone, mac) = try await pair()
        try SavingsGoalService(context: phone.context).setAside(d("499.95"), for: SavingsGoalService(context: phone.context).create(name: "Trip", target: 900))
        try SavingsGoalService(context: mac.context).create(name: "Laptop", target: 45_000)
        #expect(try await send(phone, mac).mergedGoals == 1)
        try await syncBothWays(mac, phone)
        for device in [phone, mac] {
            #expect(try Set(device.all(SavingsGoal.self).map(\.name)) == ["Trip", "Laptop"] && device.all(SavingsGoal.self).setAsideTotal == d("499.95"))
        }
    }

    @Test(arguments: [true, false]) func theNewerEditWins(phoneIsLater: Bool) async throws {
        let (phone, mac, goal, copy) = try await sharedGoal()
        let onPhone = { try SavingsGoalService(context: phone.context).setAside(100, for: goal) }, onMac = { try SavingsGoalService(context: mac.context).setAside(200, for: copy) }
        if phoneIsLater { try onMac(); try await pause(); try onPhone() } else { try onPhone(); try await pause(); try onMac() }
        try await syncBothWays(phone, mac)
        for device in [phone, mac] { #expect(try device.all(SavingsGoal.self).map(\.setAside) == [phoneIsLater ? 100 : 200]) }
    }

    @Test(arguments: [true, false]) func aDeletionWinsOverAnOlderEditOnly(deletedLast: Bool) async throws {
        let (phone, mac, goal, copy) = try await sharedGoal()
        let edit = { try SavingsGoalService(context: mac.context).setAside(200, for: copy) }, delete = { try SavingsGoalService(context: phone.context).delete(goal) }
        if deletedLast { try edit(); try await pause(); try delete() } else { try delete(); try await pause(); try edit() }
        try await syncBothWays(mac, phone)
        for device in [phone, mac] { #expect(try device.all(SavingsGoal.self).map(\.setAside) == (deletedLast ? [] : [200])) }
    }

    /// So two changes never share a moment.
    private func pause() async throws { try await Task.sleep(for: .milliseconds(5)) }

    private func sharedGoal() async throws -> (SyncDevice, SyncDevice, SavingsGoal, SavingsGoal) {
        let (phone, mac) = try await pair(), goal = try SavingsGoalService(context: phone.context).create(name: "Trip", target: 900)
        try await syncBothWays(phone, mac)
        return (phone, mac, goal, try #require(try mac.all(SavingsGoal.self).first))
    }

    private func pair() async throws -> (phone: SyncDevice, mac: SyncDevice) {
        let phone = try SyncDevice(), mac = try SyncDevice(seeded: true)
        try phone.addAccounts()
        try await syncBothWays(phone, mac)
        return (phone, mac)
    }

    @discardableResult
    private func send(_ from: SyncDevice, _ to: SyncDevice) async throws -> SyncMergeReport {
        try await to.engine.merge(SyncEnvelope(compressed: from.engine.makeEnvelope(lastKnownPeerSyncAt: nil).compressed()), choice: nil)
    }

    /// There and back. Both must then be identical, and doing it again must change nothing.
    private func syncBothWays(_ first: SyncDevice, _ second: SyncDevice) async throws {
        try await send(first, second)
        try await send(second, first)
        #expect(try first.ledgerNow() == second.ledgerNow())
        #expect(try await send(first, second).changedNothing)
    }
}
