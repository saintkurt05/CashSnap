import Foundation

/// The dates Activity covers.
enum ActivityPeriod: String, CaseIterable, Identifiable, Sendable {
    case allTime, thisMonth, lastMonth, last30Days, thisYear, custom

    var id: String { rawValue }
    var title: String {
        switch self {
        case .allTime: "All time"
        case .thisMonth: "This month"
        case .lastMonth: "Last month"
        case .last30Days: "Last 30 days"
        case .thisYear: "This year"
        case .custom: "Custom dates"
        }
    }
}

/// What Activity shows. Empty by default, which shows everything.
struct ActivityFilter: Equatable, Sendable {
    var search = ""
    /// An account, a pocket, or an institution together with its pockets.
    var accountID: UUID?
    var categoryID: String?
    var type: TransactionType?
    var period = ActivityPeriod.allTime
    /// First and last day of a custom period, both included.
    var customStart = Calendar.current.date(byAdding: .day, value: -29, to: .now) ?? .now
    var customEnd = Date.now

    /// Something other than the search text narrows the list.
    var isNarrowed: Bool { accountID != nil || categoryID != nil || type != nil || period != .allTime }
    var isSearching: Bool { !search.trimmed.isEmpty }

    mutating func clear() { self = ActivityFilter(search: search) }

    /// Nil for all time. The end is the first moment no longer included.
    func dates(now: Date = .now, calendar: Calendar = .current) -> Range<Date>? {
        func days(from start: Date, through end: Date) -> Range<Date>? {
            let first = calendar.startOfDay(for: min(start, end))
            return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(start, end))).map { first..<$0 }
        }
        func whole(_ unit: Calendar.Component, around date: Date?) -> Range<Date>? {
            date.flatMap { calendar.dateInterval(of: unit, for: $0) }.map { $0.start..<$0.end }
        }
        switch period {
        case .allTime: return nil
        case .thisMonth: return whole(.month, around: now)
        case .lastMonth: return whole(.month, around: calendar.date(byAdding: .month, value: -1, to: now))
        case .last30Days: return calendar.date(byAdding: .day, value: -29, to: now).flatMap { days(from: $0, through: now) }
        case .thisYear: return whole(.year, around: now)
        case .custom: return days(from: customStart, through: customEnd)
        }
    }

    /// The period in words, such as "December 2026" or "Nov 28 – Dec 27, 2026".
    func periodTitle(now: Date = .now, calendar: Calendar = .current) -> String {
        guard let dates = dates(now: now, calendar: calendar) else { return ActivityPeriod.allTime.title.lowercased() }
        switch period {
        case .thisMonth, .lastMonth: return dates.lowerBound.formatted(.dateTime.month(.wide).year())
        case .thisYear: return dates.lowerBound.formatted(.dateTime.year())
        default:
            let last = calendar.date(byAdding: .day, value: -1, to: dates.upperBound) ?? dates.lowerBound
            return last == dates.lowerBound ? last.formatted(date: .abbreviated, time: .omitted)
                : (dates.lowerBound..<last).formatted(.interval.month(.abbreviated).day().year())
        }
    }

    /// Positions of the matching entries, in the order given.
    func matches(in entries: [ActivityEntry], now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> [Int] {
        let dates = dates(now: now, calendar: calendar)
        let words = search.split(whereSeparator: \.isWhitespace).compactMap { SearchWord(String($0), locale: locale) }
        return entries.indices.filter { index in
            let entry = entries[index]
            return (accountID.map(entry.accountIDs.contains) ?? true)
                && (categoryID == nil || entry.categoryID == categoryID)
                && (type == nil || entry.type == type)
                && (dates?.contains(entry.date) ?? true)
                && words.allSatisfy(entry.contains)
        }
    }
}

/// One typed word, ready to compare.
struct SearchWord: Sendable {
    let text: [UInt8]
    /// Plain digits when the word is a number: "₱1,250" becomes "1250".
    let number: String?

    /// Nil when there is nothing to look for, such as a lone currency sign.
    init?(_ word: String, locale: Locale) {
        guard !word.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .currencySymbol }) else { return nil }
        text = Array(ActivityEntry.folded(word).utf8)
        let digits = word.drop { "+-−".contains($0) }
        if let value = Format.parse(String(digits), locale: locale) {
            // "12." and "12.50" are still being typed, so the zeros count.
            let plain = String(digits).unicodeScalars.filter { $0.properties.generalCategory != .currencySymbol }.map(String.init).joined()
            let parts = plain.components(separatedBy: locale.decimalSeparator ?? ".")
            let whole = Decimal.FormatStyle(locale: Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0)).rounded(rule: .down).format(value)
            number = parts.count > 1 ? "\(whole).\(parts[1])" : whole
        } else {
            number = nil
        }
    }
}

/// The searchable parts of one ledger row, read once so typing never touches the database.
struct ActivityEntry: Sendable {
    let date: Date
    let type: TransactionType
    let categoryID: String?
    /// Both sides of a transfer, and the institutions their pockets belong to.
    let accountIDs: [UUID]
    private let text: [UInt8]
    /// The amount, the fee, and the two together, as the row may show any of them.
    private let numbers: [String]

    init(_ row: Transaction) {
        date = row.date
        type = row.type
        categoryID = row.categoryID
        let sides = [row.account, row.destinationAccount].compactMap { $0 }
        let accounts = sides + sides.compactMap(\.parent)
        accountIDs = accounts.map(\.id)
        let words = [row.title, row.note, row.referenceNumber, Category.find(row.categoryID)?.name, row.asset?.name, row.accountNameSnapshot, row.destinationNameSnapshot].compactMap { $0 } + accounts.map(\.name) + row.tags
        text = Array(Self.folded(words.joined(separator: "\n")).utf8)
        let fee = row.feeInBase
        numbers = Set([abs(row.amount), abs(row.sourceAccountDelta)] + (fee > 0 ? [fee] : [])).map(Self.plain)
    }

    func contains(_ word: SearchWord) -> Bool {
        if let number = word.number, numbers.contains(where: { $0.hasPrefix(number) }) { return true }
        return text.firstRange(of: word.text) != nil
    }

    /// Without case, accents or full-width forms.
    static func folded(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }

    private static let style = Decimal.FormatStyle(locale: Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(2))
    private static func plain(_ value: Decimal) -> String { style.format(value) }
}
