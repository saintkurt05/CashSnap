import Foundation
import SwiftData
import Testing
@testable import Pitaka

private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }()
private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }

@MainActor
@Suite struct WidgetTests {
    private func settings(_ values: [String: Any] = [:]) throws -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTests-\(UUID().uuidString)"))
        defaults.set("flexible-2027-1-31", forKey: PaydaySchedule.storageKey)
        for (key, value) in values { defaults.set(value, forKey: key) }
        return defaults
    }
    private func known(_ pool: String, until end: Date = date(2027, 2, 1)) -> SafeToSpendGlance { .known(.init(pool: pool, end: end, currencyCode: "PHP", shortNote: "needed for bills")) }

    /// A ledger holding `amount`, with no bills.
    private func ledger(_ amount: Decimal) throws -> Fixture {
        let f = try Fixture()
        try f.context.fetch(FetchDescriptor<RecurringBill>()).forEach { $0.isActive = false }
        try f.ledger.save(TransactionDraft(type: .income, amount: amount, date: date(2027, 1, 1), account: try f.account("GCash")))
        return f
    }

    @Test func agreesWithTheOverview() throws {
        let f = try ledger(d("9300.50")), now = date(2027, 1, 2, 9), defaults = try settings([SafeToSpendCalculator.bufferKey: "300"])
        let glance = try WidgetUpdater.glance(from: f.context, defaults: defaults, now: now, calendar: calendar)
        let safe = SafeToSpendCalculator(payday: .flexible(through: date(2027, 1, 31)), buffer: 300, calendar: calendar)
            .snapshot(accounts: try f.context.fetch(FetchDescriptor<Account>()), bills: [], rate: nil, now: now)
        #expect(glance.reading(on: now, calendar: calendar) == .pace(perDay: safe.dailyPace, left: 9000, days: safe.daysUntilPayday, lastDay: date(2027, 1, 31)))
        #expect(safe.dailyPace == 300 && safe.daysUntilPayday == 30)
    }

    @Test(arguments: [true, false]) func hidingLeavesNoAmountBehind(isLock: Bool) throws {
        let key = isLock ? AppLock.storageKey : PrivacyMode.storageKey
        let f = try ledger(98_765), shared = try settings()
        let shown = try WidgetUpdater.glance(from: f.context, defaults: settings(), now: date(2027, 1, 2), calendar: calendar)
        #expect(SafeToSpendGlanceStore.save(shown, to: shared))
        let hidden = try WidgetUpdater.glance(from: f.context, defaults: settings([key: true]), now: date(2027, 1, 2), calendar: calendar)
        #expect(hidden == .hidden && SafeToSpendGlanceStore.save(hidden, to: shared))
        let data = try #require(shared.data(forKey: "safeToSpendGlance")), text = try #require(String(data: data, encoding: .utf8))
        #expect(!text.contains("98765") && !text.contains(where: \.isNumber))
    }

    @Test func staysRightPastMidnightAndThenAsksToBeOpened() {
        let glance = known("900")
        #expect(glance.reading(on: date(2027, 1, 30, 23), calendar: calendar) == .pace(perDay: 450, left: 900, days: 2, lastDay: date(2027, 1, 31)))
        #expect(glance.reading(on: date(2027, 1, 31), calendar: calendar) == .pace(perDay: 900, left: 900, days: 1, lastDay: date(2027, 1, 31)))
        #expect(glance.reading(on: date(2027, 2, 1), calendar: calendar) == .outdated)
    }

    @Test func roundsSoItNeverPromisesTooMuch() {
        #expect(known("1000").reading(on: date(2027, 1, 29), calendar: calendar) == .pace(perDay: 333, left: 1000, days: 3, lastDay: date(2027, 1, 31)))
        #expect(known("-120.10").reading(on: date(2027, 1, 29), calendar: calendar) == .short(121, note: "needed for bills"))
        #expect(known("0").reading(on: date(2027, 1, 29), calendar: calendar) == .pace(perDay: 0, left: 0, days: 3, lastDay: date(2027, 1, 31)))
    }

    @Test func saysWhenThereIsNothingToShow() throws {
        let empty = try Fixture()
        #expect(try WidgetUpdater.glance(from: empty.context, defaults: settings()) == .empty)
        let f = try ledger(5000)
        f.context.insert(RecurringBill(name: "Cloud", category: .subscription, amount: 10, currencyCode: "USD", billingCycle: .monthly, dueDay: 15, startDate: date(2027, 1, 1)))
        #expect(try WidgetUpdater.glance(from: f.context, defaults: settings(), now: date(2027, 1, 2), calendar: calendar) == .incomplete)
        f.context.insert(FXRateSnapshot(rate: 50, source: "Test", publishedAt: date(2027, 1, 1), fetchedAt: date(2027, 1, 1)))
        #expect(try WidgetUpdater.glance(from: f.context, defaults: settings(), now: date(2027, 1, 2), calendar: calendar) == .known(.init(pool: "4500", end: date(2027, 2, 1), currencyCode: "PHP", shortNote: "")))
    }

    @Test func savesOnlyWhenSomethingChanged() throws {
        let shared = try settings(), glance = known("0.1")
        #expect(SafeToSpendGlanceStore.load(from: shared) == nil)
        #expect(SafeToSpendGlanceStore.save(glance, to: shared) && !SafeToSpendGlanceStore.save(glance, to: shared))
        #expect(SafeToSpendGlanceStore.load(from: shared) == glance)
    }

    @Test func everySaveReachesTheWidgetWithNoScreenOpen() throws {
        let f = try ledger(3100), defaults = try settings(), now = date(2027, 1, 1)
        var seen: [SafeToSpendGlance] = []
        let observer = WidgetUpdater.observe(f.context) { if let glance = try? WidgetUpdater.glance(from: f.context, defaults: defaults, now: now, calendar: calendar) { seen.append(glance) } }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = try ExpenseLogger(context: f.context, defaults: defaults).log(100, categoryID: "food", accountID: f.account("GCash").id)
        #expect(seen.last?.reading(on: now, calendar: calendar) == .pace(perDay: 96, left: 3000, days: 31, lastDay: date(2027, 1, 31)))
    }
}
