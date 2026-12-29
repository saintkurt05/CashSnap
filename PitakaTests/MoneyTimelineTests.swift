import Foundation
import Testing
@testable import Pitaka

private func gregorian(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.firstWeekday = 1
    return calendar
}
private let manila = gregorian("Asia/Manila")
private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0, in calendar: Calendar = manila) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))!
}
private func due(_ name: String, _ date: Date, _ amount: Decimal) -> MoneyForecast.Due { .init(name: name, date: date, amount: amount) }

@Suite struct MoneyTimelineTests {
    private let now = date(2026, 12, 30, 10)
    private func forecast(_ pool: Decimal, _ dues: [MoneyForecast.Due] = []) -> MoneyForecast { .init(pool: pool, dues: dues, now: now, calendar: manila) }

    @Test func eachDayTakesItsBillsAndTheDailyAmount() {
        let line = forecast(1_000, [due("Load", date(2027, 1, 1, 20), 300), due("Old", date(2026, 12, 1), 50)]).timeline(spending: 100, through: date(2027, 1, 2, 23))
        #expect(line.days.map(\.date) == [date(2026, 12, 30), date(2026, 12, 31), date(2027, 1, 1), date(2027, 1, 2)])
        // Overdue is paid today.
        #expect(line.days.map(\.left) == [850, 750, 350, 250] && line.days.map { $0.dues.map(\.name) } == [["Old"], [], ["Load"], []])
        #expect(line.firstShortDay == nil)
    }

    @Test func nothingAfterTheLastDayCounts() {
        let line = forecast(1_000, [due("Last", date(2027, 1, 31, 23), 100), due("Next", date(2027, 2, 1), 500)]).timeline(spending: 0, through: date(2027, 1, 31))
        #expect(line.days.count == 33 && line.days.last?.left == 900)
    }

    @Test func itGoesOnBelowZero() {
        let line = forecast(250).timeline(spending: 100, through: date(2027, 1, 2))
        #expect(line.days.map(\.left) == [150, 50, -50, -150] && line.firstShortDay?.date == date(2027, 1, 1))
    }

    @Test func aPastOrFarLastDayStaysInRange() {
        #expect(forecast(100).timeline(spending: 0, through: date(2026, 1, 1)).days.count == 1)
        #expect(forecast(100).timeline(spending: 0, through: date(2040, 1, 1)).days.count == MoneyForecast.limitInDays)
    }

    /// 30 December 2026 is a Wednesday, and weeks here start on Sunday.
    @Test func weeksFollowTheCalendarAndTheHeaviestStandsOut() {
        let dues = [due("A", date(2027, 1, 5), 400), due("B", date(2027, 1, 9), 300), due("C", date(2027, 1, 12), 600), due("D", date(2027, 1, 20), 700)]
        let line = forecast(5_000, dues).timeline(spending: 0, through: date(2027, 1, 31))
        #expect(line.weeks.map(\.start) == [date(2026, 12, 30), date(2027, 1, 3), date(2027, 1, 10), date(2027, 1, 17), date(2027, 1, 24), date(2027, 1, 31)])
        #expect(line.weeks.map(\.totalDue) == [0, 700, 600, 700, 0, 0] && line.weeks.map(\.left) == [5_000, 4_300, 3_700, 3_000, 3_000, 3_000])
        #expect(line.weeks.flatMap(\.days) == line.days)
        // Two weeks match, so the earlier one.
        #expect(line.heaviestWeek?.start == date(2027, 1, 3))
    }

    @Test func oneBusyWeekIsNotTheHeaviest() {
        #expect(forecast(1_000).timeline(spending: 10, through: date(2027, 1, 31)).heaviestWeek == nil)
        #expect(forecast(1_000, [due("A", date(2027, 1, 5), 400)]).timeline(spending: 10, through: date(2027, 1, 31)).heaviestWeek == nil)
    }

    /// The day the timeline first falls short is the day after the forecast's last.
    @Test(arguments: ["Asia/Manila", "America/New_York", "Africa/Cairo"])
    func itAgreesWithTheForecast(zone: String) {
        let calendar = gregorian(zone), now = date(2027, 3, 1, 10, in: calendar), end = date(2027, 6, 30, in: calendar)
        // Cairo skips the midnight of 30 April, and New York changes its clocks on 14 March.
        let dues = [due("Overdue", date(2027, 2, 1, in: calendar), 200), due("Rent", date(2027, 3, 14, 1, in: calendar), 900), due("Load", date(2027, 4, 30, 12, in: calendar), 700)]
        for step in 0..<60 {
            let forecast = MoneyForecast(pool: Decimal(step) * 137, dues: dues, now: now, calendar: calendar), line = forecast.timeline(spending: 50, through: end)
            #expect(line.days.count == 122)
            let short = line.firstShortDay.map { calendar.dateComponents([.day], from: line.days[0].date, to: $0.date).day! }
            switch forecast.outcome(spending: 50) {
            case let .lasts(_, days, _): #expect(short == (days < 122 ? days : nil))
            case .notEvenToday: #expect(short == 0)
            case .beyond: #expect(short == nil)
            }
        }
    }

    @Test(arguments: [(date(2026, 12, 24), 12), (date(2026, 12, 25), 12), (date(2026, 12, 26), 1), (date(2026, 12, 29), 1)])
    func aMonthNearlyOverIsSkipped(now: Date, first: Int) {
        let ends = PaydaySchedule.monthEnds(from: now, calendar: manila)
        #expect(ends.count == 3 && manila.component(.month, from: ends[0]) == first)
    }
}
