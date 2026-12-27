import Foundation
import Testing
@testable import Pitaka

@Suite struct BillScheduleTests {
    let manila = TimeZone(identifier: "Asia/Manila")!
    func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = manila
        return c.date(from: DateComponents(year: y, month: m, day: day, hour: hour))!
    }
    func schedule(_ cycle: BillingCycle, day: Int = 1, start: Date) -> BillSchedule {
        BillSchedule(cycle: cycle, dueDay: day, startDate: start, timeZone: manila)
    }

    @Test func monthlyClampsToShortMonthsAndLeapYears() {
        let due = schedule(.monthly, day: 31, start: date(2027, 12, 1)).occurrences(from: date(2027, 12, 1), through: date(2028, 4, 30))
        #expect(due.map(\.dueDate) == [date(2027, 12, 31), date(2028, 1, 31), date(2028, 2, 29), date(2028, 3, 31), date(2028, 4, 30)])
        #expect(due.map(\.periodKey) == ["2027-12", "2028-01", "2028-02", "2028-03", "2028-04"])
    }

    @Test func nothingIsDueBeforeTheStartDateAndBothEndsCount() {
        let s = schedule(.monthly, day: 5, start: date(2026, 12, 6, 15))
        #expect(s.occurrences(from: date(2026, 1, 1), through: date(2027, 1, 4)).isEmpty)
        #expect(s.occurrences(from: date(2027, 1, 5, 23), through: date(2027, 1, 5, 1)).isEmpty == false)
        let sameDay = schedule(.monthly, day: 6, start: date(2026, 12, 6, 15))
        #expect(sameDay.unlogged(since: nil, through: date(2026, 12, 6, 1)).map(\.periodKey) == ["2026-12"])
    }

    @Test func yearlyUsesTheStartMonth() {
        let s = schedule(.yearly, day: 29, start: date(2026, 2, 1))
        #expect(s.occurrences(from: date(2026, 1, 1), through: date(2028, 12, 31)).map(\.dueDate)
            == [date(2026, 2, 28), date(2027, 2, 28), date(2028, 2, 29)])
        #expect(s.periodKey(for: date(2027, 2, 28)) == "2027")
    }

    @Test func weeklyRepeatsAcrossNewYearWithOneKeyPerWeek() {
        let s = schedule(.weekly, start: date(2026, 12, 18))
        let due = s.occurrences(from: date(2026, 12, 20), through: date(2027, 1, 8))
        #expect(due.map(\.dueDate) == [date(2026, 12, 25), date(2027, 1, 1), date(2027, 1, 8)])
        #expect(due.map(\.periodKey) == ["2026-W52", "2026-W53", "2027-W01"])
        #expect(due.map(\.periodKey) == due.map(\.periodKey).sorted())
    }

    @Test func unloggedCatchesUpMissedMonthsOnce() {
        let s = schedule(.monthly, day: 15, start: date(2026, 9, 1))
        #expect(s.unlogged(since: "2026-10", through: date(2026, 12, 20)).map(\.periodKey) == ["2026-11", "2026-12"])
        #expect(s.unlogged(since: "2026-12", through: date(2026, 12, 31)).isEmpty)
    }

    /// 2027: New York springs forward March 14 and falls back November 7. Cairo skips midnight itself on April 30.
    @Test(arguments: [("America/New_York", 3, 10), ("America/New_York", 11, 3), ("Africa/Cairo", 4, 30), ("Africa/Cairo", 4, 23)])
    func clockChangesNeverMoveOrHideADueDate(zone: String, month: Int, day: Int) throws {
        var c = Calendar(identifier: .gregorian); c.timeZone = try #require(TimeZone(identifier: zone))
        let start = try #require(c.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12)))
        let weekly = BillSchedule(cycle: .weekly, dueDay: 1, startDate: start, timeZone: c.timeZone)
        for week in 0...4 {
            let expected = c.startOfDay(for: try #require(c.date(byAdding: .day, value: week * 7, to: start)))
            // Asked on the due day itself, from its first moment to its last.
            #expect(weekly.occurrences(from: start, through: expected).last?.dueDate == expected)
            #expect(weekly.occurrences(from: expected, through: expected.addingTimeInterval(22 * 3600)).map(\.dueDate) == [expected])
        }
        let monthly = BillSchedule(cycle: .monthly, dueDay: day, startDate: start, timeZone: c.timeZone)
        #expect(monthly.occurrences(from: start, through: start).map(\.dueDate) == [c.startOfDay(for: start)])
    }

    @Test func weeklyKeysStayUniqueAndSortedForYears() {
        let due = schedule(.weekly, start: date(2026, 1, 1)).occurrences(from: date(2026, 1, 1), through: date(2032, 1, 1))
        let keys = due.map(\.periodKey)
        #expect(due.count == 314 && Set(keys).count == 314 && keys == keys.sorted())
    }

    @Test func leapDayBillsKeepTheirDay() {
        let yearly = schedule(.yearly, day: 29, start: date(2028, 2, 29)).occurrences(from: date(2028, 2, 29), through: date(2032, 12, 31))
        #expect(yearly.map(\.dueDate) == [date(2028, 2, 29), date(2029, 2, 28), date(2030, 2, 28), date(2031, 2, 28), date(2032, 2, 29)])
        let weekly = schedule(.weekly, start: date(2028, 2, 22)).occurrences(from: date(2028, 2, 22), through: date(2028, 3, 7))
        #expect(weekly.map(\.dueDate) == [date(2028, 2, 22), date(2028, 2, 29), date(2028, 3, 7)])
        // 2100 is not a leap year.
        #expect(schedule(.monthly, day: 30, start: date(2100, 2, 1)).occurrences(from: date(2100, 2, 1), through: date(2100, 3, 1)).map(\.dueDate) == [date(2100, 2, 28)])
    }

    @Test func theDayBelongsToTheBillsTimeZone() throws {
        // Late on December 31 in New York is already January 1 in Manila.
        let moment = date(2027, 1, 1, 9)
        let newYork = BillSchedule(cycle: .monthly, dueDay: 1, startDate: date(2026, 6, 1), timeZone: try #require(TimeZone(identifier: "America/New_York")))
        #expect(schedule(.monthly, start: date(2026, 6, 1)).periodKey(for: moment) == "2027-01")
        #expect(newYork.periodKey(for: moment) == "2026-12")
        #expect(newYork.occurrences(from: moment, through: moment).isEmpty)
    }

    @Test @MainActor func changingTheCycleResetsTheMarkerButMovingTheDayDoesNot() {
        let bill = RecurringBill(name: "Rent", category: .rent, amount: 1, dueDay: 40, startDate: date(2026, 1, 1))
        #expect(bill.dueDay == 31)
        bill.lastLoggedPeriodKey = "2026-12"
        bill.reschedule(cycle: .monthly, dueDay: 3, startDate: bill.startDate)
        #expect(bill.lastLoggedPeriodKey == "2026-12")
        bill.reschedule(cycle: .yearly, dueDay: 3, startDate: date(2027, 1, 1))
        #expect(bill.lastLoggedPeriodKey == nil)
    }
}
