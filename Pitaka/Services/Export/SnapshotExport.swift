import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Monthly totals to hand to Claude or a spreadsheet. Holds only months, categories and sums: never
/// account, pocket or bill names, balances, notes, tags, references, ids, exact dates or coins.
struct SnapshotExport: Equatable, Sendable {
    enum Period: String, CaseIterable, Identifiable, Sendable {
        case thisMonth, lastMonth, lastYear

        var id: String { rawValue }
        var title: String {
            switch self {
            case .thisMonth: "This month"
            case .lastMonth: "Last month"
            case .lastYear: "Last 12 months"
            }
        }
        /// Months before the current one. "Last 12 months" ends with the current month.
        fileprivate var monthsBack: ClosedRange<Int> {
            switch self {
            case .thisMonth: 0...0
            case .lastMonth: 1...1
            case .lastYear: 0...11
            }
        }
    }

    enum FileFormat: String, CaseIterable, Identifiable, Sendable {
        case json, csv

        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
        var contentType: UTType { self == .json ? .json : .commaSeparatedText }
    }

    /// Amounts are text, so every digit survives and the decimal separator is always a point.
    struct Line: Encodable, Equatable, Sendable {
        var name: String
        var amount: String
    }

    struct Month: Encodable, Equatable, Sendable {
        /// "2026-12"
        var month: String
        /// True for the current month, whose totals will still change.
        var isUnfinished: Bool
        var income: String
        var spent: String
        var fees: String
        var net: String
        /// Nil without income.
        var savingsRatePercent: String?
        var spendingByCategory: [Line]
        var billPaymentsByCategory: [Line]
    }

    struct FixedCosts: Encodable, Equatable, Sendable {
        var subscriptions: String
        var essentials: String
        var total: String
        /// Dollar bills missing from the sums because there is no published exchange rate.
        var dollarBillsLeftOut: Int
    }

    var format: FileFormat
    let currency: String
    let months: [Month]
    let fixedCostsPerMonth: FixedCosts

    /// `rate` must be a published rate, never a sample.
    @MainActor
    init(transactions: [Transaction], bills: [RecurringBill], rate: Decimal?, period: Period, format: FileFormat = .json,
         now: Date = .now, timeZone: TimeZone = .current) {
        self.format = format
        currency = AppDefaults.baseCurrencyCode

        // Gregorian whatever the phone is set to, like bill periods.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let all = period.monthsBack.reversed().compactMap { back -> (month: Month, isEmpty: Bool)? in
            guard let current = calendar.dateInterval(of: .month, for: now)?.start,
                  let start = calendar.date(byAdding: .month, value: -back, to: current) else { return nil }
            let parts = calendar.dateComponents([.year, .month], from: start)
            let rows = transactions.inMonth(of: start, calendar: calendar)
            let totals = LedgerTotals(rows)
            let month = Month(month: String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0), isUnfinished: back == 0,
                              income: Self.text(totals.income), spent: Self.text(totals.spent), fees: Self.text(totals.fees),
                              net: Self.text(totals.net), savingsRatePercent: totals.savingsRate.map(Self.text),
                              spendingByCategory: Self.lines(rows.filter { $0.type == .expense }) { Category.find($0.categoryID)?.name ?? "Uncategorized" },
                              billPaymentsByCategory: Self.lines(rows.filter { $0.type == .recurringBill }) { ($0.bill?.category ?? .other).title })
            return (month, totals.income == 0 && totals.spent == 0)
        }
        // Months before the first entry say nothing. A quiet month in between does.
        months = all.drop(while: \.isEmpty).map(\.month)

        let costs = BillTotals(bills, rate: rate)
        fixedCostsPerMonth = FixedCosts(subscriptions: Self.text(costs.subscriptions), essentials: Self.text(costs.essentials),
                                        total: Self.text(costs.total), dollarBillsLeftOut: costs.uncounted.count)
    }

    var isEmpty: Bool { months.isEmpty }

    /// Names the months covered, not the day it was made.
    var fileName: String {
        let span = [months.first?.month, months.count > 1 ? months.last?.month : nil].compactMap { $0 }.joined(separator: "-to-")
        return "cashsnap-summary-\(span).\(format.rawValue)"
    }

    /// Exactly what is shared.
    var text: String { format == .json ? json : csv }

    // MARK: Formats

    private struct Document: Encodable {
        var notes: [String]
        var currency: String
        var months: [Month]
        var fixedCostsPerMonth: FixedCosts
    }

    private var json: String {
        let document = Document(notes: [
            "Spent includes fees and bill payments. Net is income minus spent.",
            "Transfers, coin trades and money lent or borrowed count only for their fees.",
            "Of a bill split with others, only the own share counts.",
            "Fixed costs are what active bills cost now, averaged per month.",
            "The savings rate is left out for a month without income.",
        ], currency: currency, months: months, fixedCostsPerMonth: fixedCostsPerMonth)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(document)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// One value per row, so new categories never change the columns.
    private var csv: String {
        var rows = [["month", "unfinished", "group", "item", "value", "unit"]]
        for month in months {
            func add(_ group: String, _ item: String, _ value: String, unit: String? = nil) {
                rows.append([month.month, month.isUnfinished ? "yes" : "no", group, item, value, unit ?? currency])
            }
            add("Total", "Income", month.income)
            add("Total", "Spent, with fees and bills", month.spent)
            add("Total", "Fees", month.fees)
            add("Total", "Net", month.net)
            if let rate = month.savingsRatePercent { add("Total", "Savings rate", rate, unit: "percent") }
            month.spendingByCategory.forEach { add("Spending", $0.name, $0.amount) }
            month.billPaymentsByCategory.forEach { add("Bill payments", $0.name, $0.amount) }
        }
        let costs = fixedCostsPerMonth
        for (item, value) in [("Subscriptions", costs.subscriptions), ("Essentials", costs.essentials), ("Total", costs.total)] {
            rows.append(["", "", "Fixed costs per month now", item, value, currency])
        }
        if costs.dollarBillsLeftOut > 0 {
            rows.append(["", "", "Fixed costs per month now", "Dollar bills left out, no rate", String(costs.dollarBillsLeftOut), "bills"])
        }
        return rows.map { $0.map(Self.csvCell).joined(separator: ",") + "\r\n" }.joined()
    }

    /// Quotes what needs quoting, and disarms text a spreadsheet would run as a formula.
    static func csvCell(_ text: String) -> String {
        let isNumber = text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil
        let first = text.unicodeScalars.first { !CharacterSet.whitespacesAndNewlines.contains($0) }
        let startsFormula = first.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false
        let startsWithControl = text.unicodeScalars.first.map { $0 == "\t" || $0 == "\r" || $0 == "\n" } ?? false
        let safe = !isNumber && (startsFormula || startsWithControl) ? "'" + text : text
        // Scalars, because Swift reads "\r\n" as one character that equals neither half.
        guard safe.unicodeScalars.contains(where: { ",\"\r\n".unicodeScalars.contains($0) }) else { return safe }
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// "1234.50" in every locale.
    static func text(_ value: Decimal) -> String {
        var value = value, rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .bankers)
        return rounded.formatted(.number.grouping(.never).precision(.fractionLength(2)).locale(Locale(identifier: "en_US_POSIX")))
    }

    private static func lines(_ rows: [Transaction], name: (Transaction) -> String) -> [Line] {
        Dictionary(grouping: rows, by: name).mapValues { $0.reduce(Decimal(0)) { $0 + $1.ownAmount } }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { Line(name: $0.key, amount: text($0.value)) }
    }
}

extension SnapshotExport: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        file(.json)
        file(.csv)
        // Lets Copy paste the summary into a chat as plain text.
        ProxyRepresentation(exporting: \.text)
    }

    private static func file(_ format: FileFormat) -> some TransferRepresentation<SnapshotExport> {
        DataRepresentation(exportedContentType: format.contentType) { Data($0.text.utf8) }
            .suggestedFileName { $0.fileName }
            .exportingCondition { $0.format == format }
    }
}
