import Foundation
import SwiftData
import Testing
@testable import Pitaka

@MainActor
@Suite struct ActivityTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    private let us = Locale(identifier: "en_US")
    private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))! }
    private func sorted(_ f: Fixture) throws -> [Pitaka.Transaction] { try f.rows().sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) } }
    private func found(_ f: Fixture, _ search: String, locale: Locale? = nil) throws -> [Decimal] {
        let rows = try sorted(f)
        return ActivityFilter(search: search).matches(in: rows.map(ActivityEntry.init), locale: locale ?? us).map { rows[$0].amount }
    }

    @Test func searchCoversWordsAccentsTagsAccountsAndAmounts() throws {
        let f = try Fixture()
        let category = try #require(AppDefaults.categories.first { $0.kind == .expense })
        let maya = try f.account("Maya"), cash = try f.account("Cash")
        let pocket = try f.ledger.addAccount(name: "Daily", kind: .eWallet, parent: maya)
        try f.ledger.save(TransactionDraft(type: .expense, amount: d("1250.5"), account: cash, categoryID: category.id, note: "Café Niño", tags: ["treat"]))
        try f.ledger.save(TransactionDraft(type: .income, amount: 90, account: pocket, note: "Refund"))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 300, account: cash, destinationAccount: pocket, feeAmount: 15))

        #expect(try found(f, "cafe nino") == [d("1250.5")])
        #expect(try found(f, "TREAT") == [d("1250.5")])
        #expect(try found(f, category.name.lowercased()) == [d("1250.5")])
        // A pocket is found by its own name and its institution's, on either side of a transfer.
        #expect(try Set(found(f, "daily")) == [90, 300] && Set(found(f, "maya")) == [90, 300])
        // Every word has to match.
        #expect(try found(f, "maya refund") == [90] && found(f, "maya treat").isEmpty)

        for typed in ["1250", "1,250.5", "1250.50", "₱1,250", "-1250", "$ 1250.5"] { #expect(try found(f, typed) == [d("1250.5")], "\(typed)") }
        #expect(try found(f, "1250.51").isEmpty && found(f, "250").isEmpty)
        #expect(try found(f, "1.250,5", locale: Locale(identifier: "de_DE")) == [d("1250.5")])
        // The fee, and the total that left the account.
        #expect(try found(f, "15") == [300] && found(f, "315") == [300])
        #expect(try found(f, "   ").count == 3)
    }

    @Test func accountFilterIncludesPocketsAndBothSidesOfTransfers() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), cash = try f.account("Cash"), bank = try f.account("Landbank")
        let wallet = try f.ledger.addAccount(name: "Wallet", kind: .eWallet, parent: maya), savings = try f.ledger.addAccount(name: "Savings", kind: .eWallet, parent: maya)
        try f.ledger.save(TransactionDraft(type: .expense, amount: 1, account: wallet))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 2, account: cash, destinationAccount: savings, feeAmount: 15))
        try f.ledger.save(TransactionDraft(type: .transfer, amount: 4, account: wallet, destinationAccount: bank, feeAmount: 25))
        try f.ledger.save(TransactionDraft(type: .expense, amount: 8, account: cash))
        let rows = try sorted(f), accounts = try f.context.fetch(FetchDescriptor<Account>())
        func shown(_ account: Account) -> ActivityResult {
            ActivityLedger().result(for: rows, filter: ActivityFilter(accountID: account.id), accounts: accounts, revision: 0)
        }
        #expect(Set(shown(maya).months.flatMap(\.rows).map(\.amount)) == [1, 2, 4])
        #expect(Set(shown(savings).months.flatMap(\.rows).map(\.amount)) == [2])
        // The fee on money arriving from Cash was paid by Cash.
        #expect(shown(maya).totals.fees == 25 && shown(maya).totals.spent == 26 && shown(savings).totals.fees == 0)

        #expect(Set(shown(cash).months.flatMap(\.rows).map(\.amount)) == [2, 8] && shown(cash).totals.spent == 23)
        let transfers = ActivityFilter(accountID: cash.id, type: .transfer).matches(in: rows.map(ActivityEntry.init))
        #expect(transfers.map { rows[$0].amount } == [2])
    }

    @Test func periodsIncludeTheirFirstAndLastDay() {
        let now = date(2026, 3, 15, 9)
        func range(_ period: ActivityPeriod) -> Range<Date>? { ActivityFilter(period: period).dates(now: now, calendar: calendar) }
        #expect(range(.allTime) == nil)
        #expect(range(.thisMonth) == date(2026, 3, 1)..<date(2026, 4, 1))
        #expect(range(.lastMonth) == date(2026, 2, 1)..<date(2026, 3, 1))
        #expect(range(.last30Days) == date(2026, 2, 14)..<date(2026, 3, 16))
        #expect(range(.thisYear) == date(2026, 1, 1)..<date(2027, 1, 1))
        // Picked the wrong way round, a custom range still works.
        var custom = ActivityFilter(period: .custom, customStart: date(2026, 1, 9, 13), customEnd: date(2026, 1, 5, 8))
        #expect(custom.dates(now: now, calendar: calendar) == date(2026, 1, 5)..<date(2026, 1, 10))
        // A long month back from the 31st lands in February, not March.
        #expect(ActivityFilter(period: .lastMonth).dates(now: date(2026, 3, 31), calendar: calendar)?.lowerBound == date(2026, 2, 1))
        custom.search = "tea"; custom.clear()
        #expect(custom.search == "tea" && !custom.isNarrowed)
    }

    @Test func groupsByMonthAndNoticesEveryChange() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), now = date(2026, 3, 15)
        for (amount, day) in [(1, date(2026, 3, 1)), (2, date(2026, 2, 28, 23)), (4, date(2026, 2, 1)), (8, date(2025, 2, 1))] {
            try f.ledger.save(TransactionDraft(type: .expense, amount: Decimal(amount), date: day, account: cash))
        }
        let ledger = ActivityLedger()
        func result(_ filter: ActivityFilter = ActivityFilter(), revision: Int = 0) throws -> ActivityResult {
            ledger.result(for: try sorted(f), filter: filter, accounts: [cash], revision: revision, now: now, calendar: calendar)
        }
        #expect(try result().months.map { $0.rows.map(\.amount) } == [[1], [2, 4], [8]])
        #expect(try result().months.map(\.id) == [date(2026, 3, 1), date(2026, 2, 1), date(2025, 2, 1)])
        #expect(try result().totals.spent == 15 && result(ActivityFilter(period: .lastMonth)).totals.spent == 6)

        let row = try sorted(f)[0]
        try f.ledger.save(TransactionDraft(type: .expense, amount: row.amount, date: row.date, account: cash, note: "Taxi"), editing: row)
        #expect(try result(ActivityFilter(search: "taxi"), revision: 1).count == 1)
        try f.ledger.delete(row)
        #expect(try result(revision: 1).count == 3)
    }

    @Test func staysQuickWithThousandsOfRows() throws {
        let f = try Fixture()
        let cash = try f.account("Cash"), category = AppDefaults.categories[0]
        for index in 0..<4_000 {
            let row = Pitaka.Transaction(type: .expense, amount: Decimal(index + 1), date: .now.addingTimeInterval(-3_600 * Double(index)))
            f.context.insert(row)
            row.account = cash; row.categoryID = category.id; row.note = "Lunch number \(index)"
        }
        try f.context.save()
        let rows = try sorted(f), ledger = ActivityLedger(), clock = ContinuousClock()
        _ = ledger.result(for: rows, filter: ActivityFilter(), accounts: [], revision: 0)
        let filter = ActivityFilter(search: "lunch 39"), sameRows = rows.map { $0 }
        let typing = clock.measure { _ = ledger.result(for: rows, filter: filter, accounts: [], revision: 0) }
        let redraw = clock.measure { for _ in 0..<100 { _ = ledger.result(for: sameRows, filter: filter, accounts: [], revision: 0) } }
        // Generous, for a busy Mac and an unoptimized build. It fails if typing starts reading the database again.
        #expect(typing < .milliseconds(500) && redraw < .milliseconds(500))
    }
}
