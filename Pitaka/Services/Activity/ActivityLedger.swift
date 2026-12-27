import Foundation

/// The rows Activity shows, grouped by month, with their totals.
struct ActivityResult {
    struct Month: Identifiable {
        let id: Date
        var rows: [Transaction]
    }

    var months: [Month] = []
    var count = 0
    var totals = LedgerTotals([Transaction]())
}

/// Remembers the last answer. A redraw costs nothing until the ledger, the filter or the day changes.
@MainActor
final class ActivityLedger {
    private var rows: [Transaction] = []
    private var revision = -1
    private var entries: [ActivityEntry] = []
    private var filter: ActivityFilter?
    private var day: Date?
    private var result = ActivityResult()

    /// `rows` must be newest first. Raise `revision` when a row changed without the list itself changing.
    func result(for rows: [Transaction], filter: ActivityFilter, accounts: [Account], revision: Int, now: Date = .now,
                calendar: Calendar = .current) -> ActivityResult {
        let today = calendar.startOfDay(for: now)
        let isSameLedger = revision == self.revision && rows.count == self.rows.count && zip(rows, self.rows).allSatisfy(===)
        if isSameLedger, filter == self.filter, today == day { return result }
        if !isSameLedger { entries = rows.map(ActivityEntry.init) }
        (self.rows, self.revision, self.filter, day) = (rows, revision, filter, today)

        let shown = filter.matches(in: entries, now: now, calendar: calendar)
        var months: [ActivityResult.Month] = []
        var current: Range<Date>?
        for index in shown {
            let date = entries[index].date
            if current?.contains(date) != true {
                current = calendar.dateInterval(of: .month, for: date).map { $0.start..<$0.end }
                months.append(.init(id: current?.lowerBound ?? date, rows: []))
            }
            months[months.count - 1].rows.append(rows[index])
        }
        let account = accounts.first { $0.id == filter.accountID }
        let ids = account.map { Set(([$0] + $0.pockets).map(\.id)) }
        result = ActivityResult(months: months, count: shown.count, totals: LedgerTotals(shown.lazy.map { rows[$0] }, accountIDs: ids))
        return result
    }
}
