import CoreData
import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Pitaka

private typealias Row = Pitaka.Transaction

/// The vault from parking to deciding. Reminders go to fakes, never to the system. Every expected number is worked out by hand.
@MainActor
@Suite("Cool-off vault")
struct CoolOffVaultTests {
    /// Noon in the middle of a month, so nothing here crosses a day or a month by accident.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 12))!

    // MARK: Impact and stats

    @Test("The impact of a price is exact")
    func impact() {
        let calculator = CoolOffImpactCalculator(hourlyRate: d("125.50"))
        let result = calculator.impact(of: 1_255, safeToSpend: safe(d("10005.55")), monthlySpending: 20_000)
        #expect(result.paceBefore == 1_000 && result.paceAfter == 875 && result.paceDrop == 125 && result.shortfallAfter == 0)
        // 1,255 × 30.4375 / 20,000
        #expect(result.runwayDays == d("1.909953125") && result.workHours == 10)

        let short = CoolOffImpactCalculator().impact(of: d("1200.75"), safeToSpend: safe(1_000, buffer: 100), monthlySpending: nil)
        #expect(short.paceAfter == 0 && short.shortfallAfter == d("300.75") && short.runwayDays == nil && short.workHours == nil)
        #expect(calculator.impact(of: -5, safeToSpend: safe(1_000), monthlySpending: 100).paceDrop == 0)
    }

    @Test("What was kept adds up exactly, by the calendar month it was skipped in")
    func stats() {
        let manila = calendar("Asia/Manila"), utc = calendar("UTC")
        func item(_ price: String, skipped: String? = nil) -> CoolOffItem {
            let item = CoolOffItem(title: "Lamp", estimatedPricePHP: d(price), now: at("2026-12-01 00:00"))
            if let skipped { item.skip(at: at(skipped)) }
            return item
        }
        let bought = item("9999"), waiting = item("8")
        bought.markBought(by: UUID(), at: at("2026-12-05 10:00"))
        waiting.extend(byHours: 24 * 60, now: at("2026-12-01 00:00"))
        let items = [item("0.1", skipped: "2026-12-01 00:00"), item("0.2", skipped: "2026-12-31 23:59"), item("10", skipped: "2026-11-30 23:59"),
                     item("20", skipped: "2027-01-01 00:00"), item("40", skipped: "2025-12-10 12:00"), bought, item("7"), waiting]

        let stats = CoolOffImpactCalculator().stats(for: items, now: at("2026-12-20 12:00"), calendar: manila)
        #expect(stats == CoolOffStats(totalSavedAllTimePHP: d("70.3"), totalSavedThisMonthPHP: d("0.3"), skippedCount: 5, boughtCount: 1,
                                      activeCoolingCount: 2, readyToReviewCount: 1))
        #expect(stats.stillWaitingCount == 1)
        // Midnight on the 1st in Manila is still the month before in UTC.
        #expect(CoolOffImpactCalculator().stats(for: items, now: at("2026-12-20 12:00"), calendar: utc).totalSavedThisMonthPHP == d("20.2"))
    }

    @Test("A deleted item no longer counts, even while a screen still holds it")
    func statsWithoutDeleted() throws {
        let home = try Home(), kept = try home.park("Lamp", 500, now: now), gone = try home.park("Kettle", 70, now: now)
        for item in [kept, gone] { try home.vault.skipAndKeep(item, now: now) }
        try home.vault.delete(gone)
        let stats = CoolOffImpactCalculator().stats(for: [kept, gone], now: now)
        #expect(stats.totalSavedAllTimePHP == 500 && stats.skippedCount == 1)
    }

    // MARK: Quiet hours

    @Test("No reminder between 22:00 and 09:00", arguments: [
        ("2027-03-10 01:30", 48, "2027-03-12 09:00"), ("2027-03-10 22:15", 48, "2027-03-13 09:00"), ("2027-03-10 14:00", 48, "2027-03-12 14:00"),
        ("2027-03-10 08:59", 0, "2027-03-10 09:00"), ("2027-03-10 09:00", 0, "2027-03-10 09:00"),
        ("2027-03-10 21:59", 0, "2027-03-10 21:59"), ("2027-03-10 22:00", 0, "2027-03-11 09:00"), ("2027-12-31 23:10", 0, "2028-01-01 09:00")
    ])
    func quietHours(parked: String, hours: Int, reminded: String) {
        #expect(clamped(parked, plus: hours, "Asia/Manila") == at(reminded))
    }

    @Test("Quiet hours follow the clock on the wall when it changes", arguments: [
        // Forward on 14 March 2027: 48 hours after 21:30 is 22:30. Back on 7 November: 48 hours after 22:30 is 21:30.
        ("2027-03-12 21:30", 48, "2027-03-15 09:00"), ("2027-03-13 22:30", 0, "2027-03-14 09:00"),
        ("2027-11-05 22:30", 48, "2027-11-07 21:30"), ("2027-11-06 23:30", 0, "2027-11-07 09:00")
    ])
    func daylightSaving(parked: String, hours: Int, reminded: String) {
        #expect(clamped(parked, plus: hours, "America/New_York") == at(reminded, "America/New_York"))
    }

    // MARK: Privacy and permission

    @Test("With privacy on, nothing in a reminder says what it is about")
    func privateContent() {
        let reminder = reminder(), open = CoolOffNotificationScheduler.notificationContent(for: reminder, isPrivacyModeEnabled: false)
        #expect(open.body.contains("Marker Kettle") && open.body.contains(Format.money(4_321)))

        let content = CoolOffNotificationScheduler.notificationContent(for: reminder, isPrivacyModeEnabled: true)
        #expect(content.userInfo as? [String: String] == [CoolOffNotificationAction.itemKey: reminder.itemID.uuidString])
        let id = reminder.itemID.uuidString
        for text in [content.title, content.subtitle, content.body, content.threadIdentifier, "\(content.userInfo)".replacing(id, with: "")] {
            for secret in ["Marker", "Kettle", "Flea market", "4321", "4,321", "321"] { #expect(!text.localizedCaseInsensitiveContains(secret), "\(text)") }
        }
    }

    @Test("Hiding balances, or locking the app, rewrites a reminder that is already waiting", arguments: [true, false])
    func privacyRewrites(locks: Bool) async throws {
        let center = FakeCenter(), settings = Settings(), reminder = reminder()
        let scheduler = CoolOffNotificationScheduler(center: center, defaults: settings.defaults)
        await scheduler.schedule(reminder, mayAsk: false)
        let before = try #require(center.pending[reminder.notificationIdentifier])
        #expect(before.content.body.contains("Marker Kettle"))

        settings.defaults.set(true, forKey: locks ? AppLock.storageKey : PrivacyMode.storageKey)
        await scheduler.refresh([reminder])
        let after = try #require(center.pending[reminder.notificationIdentifier])
        #expect(!after.content.body.contains("Kettle") && !after.content.body.contains("321"))
        #expect((after.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() == (before.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate())
    }

    @Test("Only parking something may ask for permission")
    func permission() async throws {
        let center = FakeCenter(), settings = Settings(), home = try Home()
        center.status = .notDetermined
        let scheduler = CoolOffNotificationScheduler(center: center, defaults: settings.defaults)
        // What happens at launch.
        await scheduler.refresh([reminder()])
        #expect(center.timesAsked == 0 && center.pending.isEmpty)

        let item = try home.park(now: .now)
        try home.vault.extendCooldown(item, extraHours: 24, now: .now)
        await home.vault.finishReminders()
        #expect(home.reminders.asked == [true, false])
    }

    // MARK: Money

    @Test("Waiting and skipping change no number anywhere")
    func countsNowhere() throws {
        let home = try Home()
        try home.addHistory(now: now)
        let before = try home.money(now: now)
        #expect(before.runway?.monthlySpending == 600)
        let item = try home.park("Lamp", 500, now: now)
        #expect(try home.money(now: now) == before)
        try home.vault.extendCooldown(item, extraHours: 24, now: now)
        #expect(try home.money(now: now) == before)
        try home.vault.skipAndKeep(item, now: now)
        #expect(try home.money(now: now) == before)
        #expect(try home.rows().count == 2)
    }

    @Test("Buying counts the amount logged, not the price that was guessed")
    func buyingCountsWhatWasPaid() throws {
        let home = try Home()
        try home.addHistory(now: now)
        let before = try home.money(now: now), item = try home.park("Lamp", 500, now: now)
        try home.buy(item, typing: 470, on: now)

        let after = try home.money(now: now)
        #expect(after.balances["Wallet"] == 7_930 && after.balances["Savings"] == before.balances["Savings"])
        #expect(before.safe.safePool - after.safe.safePool == 470)
        #expect(before.netWorth - after.netWorth == 470)
        #expect(after.month.spent - before.month.spent == 470 && after.month.income == before.month.income)
        // This month isn't over, so the average stays and only the money itself is less: 7,930 / 600.
        #expect(after.runway?.monthlySpending == 600 && after.runway?.months == Decimal(7_930) / 600)
        #expect(item.estimatedPricePHP == 500)
    }

    // MARK: Deciding

    @Test("Park, wait more, then skip")
    func skipping() throws {
        let home = try Home(), item = try home.park(now: now)
        #expect(item.status == .cooling && !item.isReady(at: now) && item.isReady(at: now.addingTimeInterval(48 * 3_600)))
        try home.vault.extendCooldown(item, extraHours: 24, now: now)
        #expect(item.unlockAt == now.addingTimeInterval(72 * 3_600))
        // Once the pause is over, the extra day starts from now.
        let later = now.addingTimeInterval(100 * 3_600)
        try home.vault.extendCooldown(item, extraHours: 24, now: later)
        #expect(item.unlockAt == later.addingTimeInterval(24 * 3_600))
        try home.vault.skipAndKeep(item, now: later)
        #expect(item.status == .skipped && item.decidedAt == later && item.linkedTransactionID == nil)
        #expect(throws: CoolOffError.alreadyDecided) { try home.vault.extendCooldown(item, extraHours: 24, now: later) }
        #expect(try home.rows().isEmpty)
    }

    @Test("Buying links the expense and the item in one save")
    func buying() throws {
        let home = try Home(), item = try home.park("Lamp", d("499.50"), now: now)
        let model = home.quickLog(buying: item)
        #expect(model.amount == d("499.50") && model.note == "Lamp" && model.categoryID == item.categoryRaw && !model.canPause)

        var saves = 0
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: home.context, queue: nil) { _ in MainActor.assumeIsolated { saves += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        #expect(model.save(with: home.ledger))
        #expect(saves == 1 && !home.context.hasChanges)

        let row = try #require(try home.rows().first)
        #expect(item.status == .bought && item.linkedTransactionID == row.id && item.decidedAt != nil)
        #expect(row.coolOffItemID == item.id && row.type == .expense && row.amount == d("499.50"))
    }

    @Test("Correcting the expense keeps the link and the day it was decided")
    func editingKeepsTheLink() throws {
        let home = try Home(), item = try home.park(now: now), row = try home.buy(item), decided = item.decidedAt
        let editor = EntryEditorModel(row: row, ledger: home.ledger)
        editor.fields.amount = "450"
        #expect(editor.save(with: home.ledger))
        #expect(row.amount == 450 && row.coolOffItemID == item.id)
        #expect(item.status == .bought && item.linkedTransactionID == row.id && item.decidedAt == decided)
    }

    @Test("Without its expense, the item is undecided again", arguments: [true, false])
    func undoingAPurchase(deletes: Bool) throws {
        let home = try Home(), item = try home.park(now: now), row = try home.buy(item)
        #expect(item.status == .bought)
        if deletes {
            try home.ledger.delete(row)
        } else {
            try home.ledger.save(TransactionDraft(type: .income, amount: row.amount, account: row.account), editing: row)
            #expect(row.coolOffItemID == nil)
        }
        #expect(item.status == .cooling && item.linkedTransactionID == nil && item.decidedAt == nil)
    }

    @Test("A save that is refused leaves the item cooling, and logs nothing")
    func refusedSave() throws {
        let folder = Folder()
        do {
            let home = try Home(container: AppStore.makeContainer(url: folder.store))
            try home.addAccounts()
            try home.park(now: now)
        }
        // Opened for reading only, so the save itself fails.
        let schema = Schema(versionedSchema: PitakaSchemaV1.self)
        let home = try Home(container: ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: folder.store, allowsSave: false)))
        let item = try #require(try home.items().first), model = home.quickLog(buying: item)
        #expect(!model.save(with: home.ledger) && model.errorMessage != nil)
        #expect(item.status == .cooling && item.linkedTransactionID == nil && !home.context.hasChanges)
        #expect(try home.rows().isEmpty)
        #expect(try home.account("Wallet").balance == 10_000)
    }

    @Test("Bought for two: the item is bought, and only your share is spending")
    func buyingWithASplit() throws {
        let home = try Home(), item = try home.park("Lamp", 500, now: now), model = home.quickLog(buying: item)
        model.split = [QuickLogModel.SplitPerson(name: "Test Friend", amountText: "200")]
        #expect(model.save(with: home.ledger))
        let row = try #require(try home.rows().first)
        #expect(item.status == .bought && item.linkedTransactionID == row.id && row.coolOffItemID == item.id)
        #expect(row.amount == 500 && LedgerTotals([row]).spent == 300)
        #expect(try home.account("Wallet").balance == 9_500)
        #expect(try home.context.fetch(FetchDescriptor<DebtEntry>()).map(\.principalAmount) == [200])
    }

    @Test("Skipping right after parking leaves no reminder, however slow the first one is")
    func skipOvertakesPark() async throws {
        let home = try Home()
        home.reminders.isSlow = true
        let kept = try home.park(now: now), item = try home.park(now: now)
        // Another screen has its own service.
        let other = CoolOffVaultService(context: home.context, scheduler: home.reminders)
        try other.skipAndKeep(item, now: now)
        await other.finishReminders()
        #expect(Array(home.reminders.pending.keys) == [kept.notificationIdentifier])
    }

    @Test("Bought twice: undoing either expense leaves it bought by the other", arguments: [true, false])
    func boughtTwice(undoesFirst: Bool) throws {
        let home = try Home(), item = try home.park(now: now)
        // Both sheets were open before either was saved.
        let models = [home.quickLog(buying: item), home.quickLog(buying: item)]
        for model in models { #expect(model.save(with: home.ledger)) }
        let rows = try models.map { try #require($0.saved) }, decided = item.decidedAt
        #expect(item.linkedTransactionID == rows[0].id && rows.allSatisfy { $0.coolOffItemID == item.id })
        let (undone, kept) = undoesFirst ? (rows[0], rows[1]) : (rows[1], rows[0])
        try home.ledger.delete(undone)
        #expect(item.status == .bought && item.linkedTransactionID == kept.id && item.decidedAt == decided)
        try home.ledger.delete(kept)
        #expect(item.status == .cooling && item.linkedTransactionID == nil)
    }

    @Test("A reminder names the pause that was chosen, until it is extended")
    func titleAfterExtending() throws {
        let home = try Home(), item = try home.park(now: now)
        func title() -> String { CoolOffNotificationScheduler.notificationContent(for: CoolOffReminder(item), isPrivacyModeEnabled: false).title }
        #expect(title() == "48h Cool-Off Complete")
        try home.vault.extendCooldown(item, extraHours: 24, now: now)
        #expect(title() == "Cool-Off Complete")
    }

    // MARK: Moving it to savings

    @Test("What was kept goes to savings, and never to the account it comes from", arguments: [false, true])
    func saving(savingsAreSpendable: Bool) throws {
        let home = try Home()
        try home.ledger.setSpendable(savingsAreSpendable, home.account("Savings"))
        // The last transfer left from the savings, so that is the account it would suggest.
        try home.ledger.save(TransactionDraft(type: .transfer, amount: 100, account: home.account("Savings"), destinationAccount: home.account("Wallet")))
        let model = QuickLogModel(saving: 500)
        try home.prepare(model)
        #expect(model.mode == .transfer && model.amount == 500)
        #expect(model.destination?.name == "Savings" && model.account?.name == "Wallet")
        #expect(model.save(with: home.ledger))
        #expect(try home.account("Savings").balance == 10_400 && home.account("Wallet").balance == 9_600)
    }

    @Test("With savings as the only account, there is nothing to move from")
    func savingWithOneAccount() throws {
        let home = try Home()
        try AccountLifecycleService(context: home.ledger.context).delete(home.account("Wallet"))
        let model = QuickLogModel(saving: 500)
        try home.prepare(model)
        #expect(model.destination?.name == "Savings" && model.account == nil && model.missing != nil)
    }

    // MARK: Backup and older stores

    @Test("A backup brings every item back as it was")
    func backup() throws {
        let home = try homeWithEveryStatus(), backup = try LedgerBackup(of: home.context, now: now)
        #expect(Set(try #require(backup.coolOffs).map(\.status)) == ["cooling", "skipped", "bought"])

        let other = try Home()
        try other.park("In the way", 1, now: now)
        try LedgerBackup.read(backup.encoded()).restore(into: other.context)
        #expect(try LedgerBackup(of: other.context, now: now) == backup)
        #expect(try other.items().allSatisfy { $0.notificationIdentifier == CoolOffReminder.identifier(for: $0.id) })
    }

    @Test("A version 3 backup, from before the vault, still opens")
    func olderBackup() throws {
        let home = try homeWithEveryStatus()
        var json = try #require(try JSONSerialization.jsonObject(with: LedgerBackup(of: home.context).encoded()) as? [String: Any])
        json["version"] = 3
        json["coolOffs"] = nil
        json["transactions"] = try #require(json["transactions"] as? [[String: Any]]).map { $0.filter { $0.key != "coolOffItemID" } }

        let other = try Home()
        try LedgerBackup.read(JSONSerialization.data(withJSONObject: json)).restore(into: other.context)
        #expect(try other.items().isEmpty)
        #expect(try other.rows().map(\.amount) == [500] && other.account("Wallet").balance == 9_500)
    }

    /// Core Data takes a real store back to the model without the vault. That leaves the same tables and model hashes an older version wrote.
    @Test("A store from before the vault opens in place, with everything in it")
    func olderStore() throws {
        let folder = Folder(), before: LedgerBackup
        do {
            let home = try Home(container: AppStore.makeContainer(url: folder.store))
            try home.addAccounts()
            try home.addHistory(now: now)
            before = try LedgerBackup(of: home.context, now: now)
        }
        let old = try #require(NSManagedObjectModel.makeManagedObjectModel(for: PitakaSchemaV1.models)?.mutableCopy() as? NSManagedObjectModel)
        old.entities.removeAll { $0.name == "CoolOffItem" }
        old.entitiesByName["Transaction"]?.properties.removeAll { $0.name == "coolOffItemID" }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: old)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: folder.store, options: [
            NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true, NSPersistentHistoryTrackingKey: true
        ])
        try coordinator.remove(store)
        func hashes() throws -> [String: Data] {
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: folder.store)
            return try #require(metadata[NSStoreModelVersionHashesKey] as? [String: Data])
        }
        let oldHashes = try hashes()
        try #require(oldHashes["CoolOffItem"] == nil && oldHashes["Transaction"] != nil)

        let home = try Home(container: AppStore.makeContainer(url: folder.store)), newHashes = try hashes()
        #expect(newHashes["CoolOffItem"] != nil && newHashes["Transaction"] != oldHashes["Transaction"] && newHashes["Account"] == oldHashes["Account"])
        #expect(try LedgerBackup(of: home.context, now: now) == before)
        let item = try home.park(now: now)
        try home.buy(item)
        #expect(item.status == .bought)
    }

    // MARK: Sync

    @Test("Parked on one device, waiting on the other")
    func syncParking() async throws {
        let (phone, mac) = try await pair()
        let item = try phone.park("Lamp", d("499.95"), now: now)
        #expect(try await send(phone, mac).mergedCoolOffs == 1)
        try await syncBothWays(phone, mac)
        let copy = try #require(try mac.items().first)
        #expect(copy.id == item.id && copy.title == "Lamp" && copy.estimatedPricePHP == d("499.95") && copy.unlockAt == item.unlockAt && copy.status == .cooling)
        #expect(copy.notificationIdentifier == item.notificationIdentifier)
    }

    @Test("Skipped on one and extended on the other: the later one wins", arguments: [true, false])
    func syncNewestWins(skipIsLater: Bool) async throws {
        let (phone, mac) = try await pair(), item = try phone.park(now: now)
        try await syncBothWays(phone, mac)
        let copy = try #require(try mac.items().first)
        let skip = { try phone.vault.skipAndKeep(item, now: now) }, extend = { try mac.vault.extendCooldown(copy, extraHours: 24, now: now) }
        if skipIsLater { try extend(); try skip() } else { try skip(); try extend() }
        #expect(item.updatedAt != copy.updatedAt)
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            let result = try #require(try device.items().first)
            #expect(result.status == (skipIsLater ? .skipped : .cooling))
            #expect(result.unlockAt == now.addingTimeInterval((skipIsLater ? 48 : 72) * 3_600))
        }
    }

    @Test("Bought on one and skipped on the other: it was bought, because the money is gone", arguments: [true, false])
    func syncBoughtWins(skipIsLater: Bool) async throws {
        let (phone, mac) = try await pair(), item = try phone.park(now: now)
        try await syncBothWays(phone, mac)
        let copy = try #require(try mac.items().first)
        if skipIsLater { try phone.buy(item); try mac.vault.skipAndKeep(copy) } else { try mac.vault.skipAndKeep(copy); try phone.buy(item) }
        try await syncBothWays(mac, phone)
        for device in [phone, mac] {
            let row = try #require(try device.rows().first), result = try #require(try device.items().first)
            #expect(result.status == .bought && result.linkedTransactionID == row.id && result.decidedAt != nil && row.coolOffItemID == result.id)
            #expect(try device.account("Wallet").balance == 9_500)
        }
    }

    @Test("Deleting an item, or the expense that bought it, reaches the other device")
    func syncDeleting() async throws {
        let (phone, mac) = try await pair()
        let parked = try phone.park("Lamp", now: now), bought = try phone.park("Kettle", now: now)
        try phone.buy(bought)
        try await syncBothWays(phone, mac)
        try phone.vault.delete(parked)
        try mac.ledger.delete(try #require(try mac.rows().first))
        // The device that still has the item goes first, which is when it could bring it back.
        try await syncBothWays(mac, phone)
        for device in [phone, mac] {
            #expect(try device.items().map(\.title) == ["Kettle"])
            #expect(try device.items().first?.status == .cooling && device.rows().isEmpty)
            #expect(try device.account("Wallet").balance == 10_000)
        }
    }

    @Test("Deleted on one and renamed later on the other: it stays, and stays bought")
    func syncDeletedThenRenamed() async throws {
        let (phone, mac) = try await pair(), item = try phone.park(now: now)
        try phone.buy(item)
        try await syncBothWays(phone, mac)
        try phone.vault.delete(item)
        let copy = try #require(try mac.items().first)
        try mac.vault.update(copy, title: "Desk lamp", price: 500, categoryID: copy.categoryRaw, sourceNote: nil)
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            let result = try #require(try device.items().first), row = try #require(try device.rows().first)
            #expect(result.title == "Desk lamp" && result.status == .bought && result.linkedTransactionID == row.id && row.coolOffItemID == result.id)
        }
    }

    @Test("Logged as an expense here and as a transfer there: the transfer doesn't buy it")
    func syncTransferDoesNotBuy() async throws {
        let (phone, mac) = try await pair(), item = try phone.park(now: now)
        try await syncBothWays(phone, mac)
        let row = try phone.buy(item)
        let editor = EntryEditorModel(row: row, ledger: phone.ledger)
        editor.fields.reference = "TESTREF12345"
        #expect(editor.save(with: phone.ledger))
        try mac.ledger.save(TransactionDraft(type: .transfer, amount: 500, account: mac.account("Wallet"), destinationAccount: mac.account("Savings"), referenceNumber: "TESTREF12345"))
        try await syncBothWays(phone, mac)
        for device in [phone, mac] {
            let kept = try device.rows(), result = try #require(try device.items().first)
            #expect(kept.map(\.type) == [.transfer] && kept.first?.coolOffItemID == nil)
            #expect(result.status == .cooling && result.linkedTransactionID == nil)
        }
    }

    // MARK: Helpers

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func at(_ text: String, _ zone: String = "Asia/Manila") -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: zone)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func clamped(_ parked: String, plus hours: Int, _ zone: String) -> Date {
        CoolOffNotificationScheduler.clampedNotificationDate(for: at(parked, zone).addingTimeInterval(TimeInterval(hours * 3_600)), calendar: calendar(zone))
    }

    private func safe(_ balance: Decimal, buffer: Decimal = 0) -> SafeToSpendSnapshot {
        SafeToSpendSnapshot(holdings: [.init(id: UUID(), name: "Wallet", balance: balance)], parked: [], unpaid: [], paid: [], buffer: buffer,
                            nextPayday: now, daysUntilPayday: 10)
    }

    /// Due in the real future, because a trigger goes by the real clock.
    private func reminder() -> CoolOffReminder {
        CoolOffReminder(CoolOffItem(title: "Marker Kettle", estimatedPricePHP: 4_321, sourceNote: "Flea market", now: .now))
    }

    private func homeWithEveryStatus() throws -> Home {
        let home = try Home()
        try home.vault.extendCooldown(home.park("Shoes", d("5495.123456789"), now: now), extraHours: 24, now: now)
        try home.vault.skipAndKeep(home.park("Keyboard", 6_990, now: now), now: now)
        try home.buy(home.park("Lamp", 500, now: now))
        return home
    }

    /// Two devices that share a ledger.
    private func pair() async throws -> (phone: Home, mac: Home) {
        let phone = try Home(), mac = try Home(container: AppStore.makeContainer(inMemory: true))
        try SeedData.installIfNeeded(in: mac.context)
        try await syncBothWays(phone, mac)
        return (phone, mac)
    }

    /// Packed and unpacked, as on the way between two devices.
    @discardableResult
    private func send(_ from: Home, _ to: Home) async throws -> SyncMergeReport {
        let packed = try await from.engine.makeEnvelope(lastKnownPeerSyncAt: nil).compressed()
        return try await to.engine.merge(SyncEnvelope(compressed: packed), choice: nil)
    }

    /// There and back. Both must then be identical, and doing it again must change nothing.
    private func syncBothWays(_ first: Home, _ second: Home) async throws {
        try await send(first, second)
        try await send(second, first)
        let result = try LedgerBackup(of: first.context, now: now)
        #expect(try LedgerBackup(of: second.context, now: now) == result)
        #expect(try await send(first, second).changedNothing)
        #expect(try await send(second, first).changedNothing)
        #expect(try LedgerBackup(of: first.context, now: now) == result && LedgerBackup(of: second.context, now: now) == result)
    }
}

/// One device: a ledger with a wallet and savings of 10,000 each, its vault, and reminders that go nowhere.
@MainActor
private final class Home {
    /// Every number a parked item must leave alone.
    struct Money: Equatable {
        let balances: [String: Decimal], safe: SafeToSpendSnapshot, runway: Runway?, month: LedgerTotals, netWorth: Decimal
    }
    let container: ModelContainer
    let reminders = FakeReminders()
    private let folder = Folder(), settings = Settings()
    private(set) lazy var engine = SyncMergeEngine(modelContainer: container, backupFolder: folder.url, settingsSuite: settings.name, deviceID: UUID().uuidString)

    init(container: ModelContainer) { self.container = container }
    convenience init() throws {
        try self.init(container: AppStore.makeContainer(inMemory: true))
        try addAccounts()
    }

    var context: ModelContext { container.mainContext }
    var ledger: LedgerService { LedgerService(context: context) }
    var vault: CoolOffVaultService { CoolOffVaultService(context: context, scheduler: reminders) }

    func addAccounts() throws {
        try ledger.addAccount(name: "Wallet", kind: .eWallet, openingBalance: 10_000)
        try ledger.addAccount(name: "Savings", kind: .bank, isSpendable: false, openingBalance: 10_000)
    }

    /// 600 spent last month and 1,000 this month, with both months counted from their first day.
    func addHistory(now: Date) throws {
        let calendar = Calendar.current, month = try #require(calendar.dateInterval(of: .month, for: now)?.start)
        for (amount, date) in [(600, calendar.date(byAdding: .month, value: -1, to: month)), (1_000, month)] as [(Decimal, Date?)] {
            try ledger.save(TransactionDraft(type: .expense, amount: amount, date: #require(date), account: account("Wallet")))
        }
    }

    @discardableResult
    func park(_ title: String = "Lamp", _ price: Decimal = 500, now: Date) throws -> CoolOffItem {
        let category = try #require(AppDefaults.categories.first { $0.kind == .expense }).id
        return try vault.parkItem(title: title, price: price, categoryID: category, sourceNote: "Test shop", duration: .hours48, now: now)
    }

    func prepare(_ model: QuickLogModel) throws {
        model.prepare(accounts: try context.fetch(FetchDescriptor<Account>()), history: try rows(), assets: [], fx: nil)
    }

    /// The logging sheet as it opens for an item.
    func quickLog(buying item: CoolOffItem) -> QuickLogModel {
        let model = QuickLogModel(buying: item)
        #expect(throws: Never.self) {
            try prepare(model)
            model.select(account: try account("Wallet"))
        }
        return model
    }

    /// Through the logging sheet, with whole `digits` typed over the price it starts with.
    @discardableResult
    func buy(_ item: CoolOffItem, typing amount: Int? = nil, on date: Date = .now) throws -> Row {
        let model = quickLog(buying: item)
        if let amount { String(amount).compactMap(\.wholeNumberValue).forEach { model.press(.digit($0)) } }
        model.date = date
        #expect(model.save(with: ledger))
        return try #require(model.saved)
    }

    func rows() throws -> [Row] { try context.fetch(FetchDescriptor<Row>()) }
    func items() throws -> [CoolOffItem] { try context.fetch(FetchDescriptor<CoolOffItem>()) }
    func account(_ name: String) throws -> Account { try #require(try context.fetch(FetchDescriptor<Account>()).first { $0.name == name }) }

    func money(now: Date) throws -> Money {
        let accounts = try context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)])), rows = try rows()
        let safe = SafeToSpendCalculator(payday: .monthly(day: 31)).snapshot(accounts: accounts, bills: [], rate: nil, now: now)
        return Money(balances: Dictionary(uniqueKeysWithValues: accounts.map { ($0.name, $0.balance) }), safe: safe,
                     runway: Runway(rows, spendable: safe.spendablePool, now: now), month: LedgerTotals(rows.inMonth(of: now)),
                     netWorth: NetWorth(accounts: accounts, coins: CryptoSummary([]), rate: nil).total())
    }
}

@MainActor
private final class FakeReminders: CoolOffNotificationScheduling {
    private(set) var pending: [String: CoolOffReminder] = [:]
    private(set) var asked: [Bool] = []
    var isSlow = false

    func schedule(_ reminder: CoolOffReminder, mayAsk: Bool) async {
        asked.append(mayAsk)
        if isSlow { try? await Task.sleep(for: .milliseconds(100)) }
        pending[reminder.notificationIdentifier] = reminder
    }
    func cancel(_ identifiers: [String]) { identifiers.forEach { pending[$0] = nil } }
    func refresh(_ reminders: [CoolOffReminder]) async {}
}

/// Stands in for the system's notification centre.
@MainActor
private final class FakeCenter: ReminderCenter {
    var status = UNAuthorizationStatus.authorized
    private(set) var timesAsked = 0
    private(set) var pending: [String: UNNotificationRequest] = [:]

    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func askPermission() async { timesAsked += 1 }
    func pendingReminders(_ prefix: String) async -> [UNNotificationRequest] { Array(pending.values) }
    func deliveredReminders(_ prefix: String) async -> [DeliveredReminder] { [] }
    func add(_ request: UNNotificationRequest) async throws { pending[request.identifier] = request }
    func removePending(_ identifiers: [String]) { identifiers.forEach { pending[$0] = nil } }
    func removeDelivered(_ identifiers: [String]) {}
}

/// Settings of its own, gone when the test is.
private final class Settings {
    let name = "CoolOffVaultTests-\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: name)! }
    deinit { UserDefaults.standard.removePersistentDomain(forName: name) }
}

/// A folder of its own, gone when the test is.
private final class Folder {
    let url = URL.temporaryDirectory.appending(path: "CoolOffVaultTests-\(UUID().uuidString)")
    var store: URL { url.appending(path: "test.store") }
    init() {
        Self.sweep
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Clears what earlier runs left, once, before this run makes its first folder.
    /// Nothing is deleted during a run: SQLite can still have a store open after its container is let go.
    private static let sweep: Void = {
        let files = FileManager.default
        let left = (try? files.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for folder in left where folder.lastPathComponent.hasPrefix("CoolOffVaultTests-") { try? files.removeItem(at: folder) }
    }()
}
