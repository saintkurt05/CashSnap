import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Pitaka

/// Which mornings a reminder comes, what it says, and that paid or private things leave no trace.
@MainActor
struct DueReminderTests {
    private let zone = TimeZone(identifier: "Asia/Manila")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    private func bill(_ name: String, day: Int, from start: Date, cycle: BillingCycle = .monthly) -> RecurringBill {
        RecurringBill(name: name, category: .subscription, amount: 1234, billingCycle: cycle, dueDay: day, startDate: start)
    }
    private func upcoming(_ bills: [RecurringBill], _ people: [DebtPerson] = [], now: Date) -> [DueReminder] {
        DueReminder.upcoming(bills: bills, people: people, now: now, timeZone: zone)
    }

    // Bills use the phone's own time zone for due dates, so these run in it.
    private var local: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
    private func here(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        local.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func remindsThreeDaysBeforeAndOnTheDay() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let rent = bill("Rent", day: 5, from: here(2027, 1, 1))
        context.insert(rent)
        let found = DueReminder.upcoming(bills: [rent], people: [], now: here(2026, 12, 29, 12))
        #expect(found.prefix(2).map(\.identifier) == ["due-2027-1-2", "due-2027-1-5"])
        #expect(found.prefix(2).map(\.title) == ["Due in 3 days", "Due today"])
        #expect(found[0].body(isHidden: false) == "Rent" && found[1].dateComponents.hour == 9)
        #expect(found.allSatisfy { $0.screen == .bills })
        // February's too, as long as it is within 60 days.
        #expect(found.map(\.identifier).contains("due-2027-2-5"))
    }

    @Test func aPaidOrPausedBillIsNotMentioned() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let paid = bill("Paid", day: 5, from: here(2027, 1, 1)), paused = bill("Paused", day: 6, from: here(2027, 1, 1))
        context.insert(paid); context.insert(paused)
        paid.lastLoggedPeriodKey = "2027-01"
        paused.isActive = false
        let found = DueReminder.upcoming(bills: [paid, paused], people: [], now: here(2027, 1, 1, 8))
        #expect(found.map(\.identifier) == ["due-2027-2-2", "due-2027-2-5"])
    }

    @Test func todayCountsOnlyBeforeNine() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let rent = bill("Rent", day: 5, from: here(2027, 1, 1))
        context.insert(rent)
        #expect(DueReminder.upcoming(bills: [rent], people: [], now: here(2027, 1, 5, 8)).first?.identifier == "due-2027-1-5")
        #expect(DueReminder.upcoming(bills: [rent], people: [], now: here(2027, 1, 5, 9)).first?.identifier == "due-2027-2-2")
    }

    @Test func oneReminderADayCoversBoth() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let bills = [bill("Rent", day: 5, from: here(2027, 1, 1)), bill("Load", day: 8, from: here(2027, 1, 1))]
        bills.forEach(context.insert)
        let day = try #require(DueReminder.upcoming(bills: bills, people: [], now: here(2027, 1, 4)).first { $0.identifier == "due-2027-1-5" })
        #expect(day.title == "Due today")
        #expect(day.body(isHidden: false) == "Rent. Due in 3 days: Load")
        #expect(day.body(isHidden: true) == "1 payment. Due in 3 days: 1 payment")
    }

    @Test func onlyDebtsYouOweWithADateCount() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let person = DebtPerson(displayName: "Mia")
        context.insert(person)
        func owe(_ direction: DebtDirection, _ due: Date?, paid: Decimal = 0, settled: Bool = false) {
            let entry = DebtEntry(direction: direction, principalAmount: 500, reason: "Lunch", dateLent: date(2026, 12, 1))
            entry.promisedDueDate = due
            entry.isSettled = settled
            context.insert(entry)
            entry.person = person
            if paid > 0 {
                let payment = DebtPayment(amount: paid, date: date(2026, 12, 2))
                context.insert(payment)
                payment.entry = entry
            }
        }
        owe(.iOwe, date(2027, 1, 10, 15), paid: 100)
        owe(.iOwe, date(2027, 1, 10, 18))
        owe(.iOwe, nil)
        owe(.iOwe, date(2027, 1, 20), settled: true)
        owe(.owedToMe, date(2027, 1, 15))
        let found = upcoming([], [person], now: date(2027, 1, 1))
        #expect(found.map(\.identifier) == ["due-2027-1-7", "due-2027-1-10"])
        // Two debts to one person on one day are said once.
        #expect(found[1].body(isHidden: false) == "What you owe Mia")
        #expect(found[1].body(isHidden: true) == "1 payment" && found[1].screen == .accounts)
    }

    @Test func neverSaysAnAmountAndStaysShort() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let bills = (1...6).map { bill("Bill \($0)", day: 5, from: here(2027, 1, 1)) } + [bill(String(repeating: "Long ", count: 40), day: 5, from: here(2027, 1, 1))]
        bills.forEach(context.insert)
        for reminder in DueReminder.upcoming(bills: bills, people: [], now: here(2027, 1, 1)) {
            let text = reminder.title + reminder.body(isHidden: false)
            #expect(!text.contains("1234") && !text.contains("1,234") && !text.contains(Format.symbol))
            #expect(reminder.body(isHidden: false).contains("4 more") && text.count < 120)
            #expect(!reminder.body(isHidden: true).contains("Bill"))
        }
    }

    @Test func staysWithinWhatIOSKeeps() throws {
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let bills = (0..<7).map { bill("Weekly \($0)", day: 1, from: here(2027, 1, 1 + $0), cycle: .weekly) }
        bills.forEach(context.insert)
        let found = DueReminder.upcoming(bills: bills, people: [], now: here(2027, 1, 1))
        #expect(found.count == DueReminder.limit)
        #expect(found.map(\.day) == found.map(\.day).sorted() && Set(found.map(\.identifier)).count == found.count)
    }

    // MARK: Scheduling

    private func sample(_ day: Int, _ name: String) -> DueReminder {
        DueReminder(day: date(2027, 1, day), today: [.init(name: name)], calendar: calendar)
    }

    @Test func pendingRemindersFollowTheList() async {
        let center = FakeCenter(), scheduler = DueReminderScheduler(center: center)
        await scheduler.refresh([sample(5, "Rent"), sample(9, "Load")], isHidden: false, isSeen: false)
        #expect(Set(center.pending.keys) == ["due-2027-1-5", "due-2027-1-9"] && center.timesAdded == 2)
        // The same list again changes nothing.
        await scheduler.refresh([sample(5, "Rent"), sample(9, "Load")], isHidden: false, isSeen: false)
        #expect(center.timesAdded == 2)
        // Rent was paid, and names became private.
        await scheduler.refresh([sample(9, "Load")], isHidden: true, isSeen: false)
        #expect(center.pending.mapValues(\.content.body) == ["due-2027-1-9": "1 payment"])
        await scheduler.refresh([], isHidden: false, isSeen: false)
        #expect(center.pending.isEmpty)
    }

    @Test func fires9AMLocalTimeOnce() async throws {
        let center = FakeCenter()
        await DueReminderScheduler(center: center).refresh([sample(5, "Rent")], isHidden: false, isSeen: false)
        let trigger = try #require(center.pending["due-2027-1-5"]?.trigger as? UNCalendarNotificationTrigger)
        let parts = trigger.dateComponents
        #expect([parts.year, parts.month, parts.day, parts.hour] == [2027, 1, 5, 9] && parts.timeZone == nil && !trigger.repeats)
    }

    @Test func withoutPermissionNothingIsKeptAndNothingAsks() async {
        let center = FakeCenter(), scheduler = DueReminderScheduler(center: center)
        await scheduler.refresh([sample(5, "Rent")], isHidden: false, isSeen: false)
        center.status = .denied
        await scheduler.refresh([sample(5, "Rent")], isHidden: false, isSeen: false)
        #expect(center.pending.isEmpty && center.timesAsked == 0)
        #expect(await scheduler.requestPermission() == false)
        // Asking again after a no does nothing on iOS, so it isn't tried.
        #expect(center.timesAsked == 0)
        center.status = .notDetermined
        #expect(await scheduler.requestPermission() == false)
        #expect(center.timesAsked == 1)
    }

    @Test func aFailedRewriteDoesNotLeaveTheOldText() async {
        let center = FakeCenter(), scheduler = DueReminderScheduler(center: center)
        await scheduler.refresh([sample(5, "Rent")], isHidden: false, isSeen: false)
        center.fails = true
        await scheduler.refresh([sample(5, "Rent")], isHidden: true, isSeen: false)
        #expect(center.pending.isEmpty)
    }

    @Test func openingTheAppClearsOnlyDueReminders() async {
        let center = FakeCenter(), scheduler = DueReminderScheduler(center: center)
        center.delivered = ["due-2027-1-2", "cool-off-1"]
        await scheduler.refresh([], isHidden: false, isSeen: false)
        #expect(center.delivered.count == 2)
        await scheduler.refresh([], isHidden: false, isSeen: true)
        #expect(center.delivered == ["cool-off-1"])
    }

    @Test func aTapOpensTheRightScreen() {
        let info = DueReminderScheduler.content(for: sample(5, "Rent"), isHidden: false).userInfo
        #expect(DueReminder.screen(for: UNNotificationDefaultActionIdentifier, userInfo: info) == .bills)
        #expect(DueReminder.screen(for: UNNotificationDismissActionIdentifier, userInfo: info) == nil)
        #expect(DueReminder.screen(for: UNNotificationDefaultActionIdentifier, userInfo: [:]) == nil)
        #expect(CoolOffNotificationScheduler.action(for: UNNotificationDefaultActionIdentifier, userInfo: info) == nil)
    }
}

/// Stands in for the system's notification centre.
@MainActor
private final class FakeCenter: ReminderCenter {
    var status = UNAuthorizationStatus.authorized
    var fails = false
    var delivered: [String] = []
    private(set) var timesAsked = 0, timesAdded = 0
    private(set) var pending: [String: UNNotificationRequest] = [:]

    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func askPermission() async { timesAsked += 1; status = .denied }
    func pendingReminders(_ prefix: String) async -> [UNNotificationRequest] { pending.values.filter { $0.identifier.hasPrefix(prefix) } }
    func deliveredReminders(_ prefix: String) async -> [DeliveredReminder] {
        delivered.filter { $0.hasPrefix(prefix) }.map { DeliveredReminder(identifier: $0, date: .now, body: "") }
    }
    func add(_ request: UNNotificationRequest) async throws {
        if fails { throw CocoaError(.fileWriteUnknown) }
        timesAdded += 1
        pending[request.identifier] = request
    }
    func removePending(_ identifiers: [String]) { identifiers.forEach { pending[$0] = nil } }
    func removeDelivered(_ identifiers: [String]) { delivered.removeAll { identifiers.contains($0) } }
}
