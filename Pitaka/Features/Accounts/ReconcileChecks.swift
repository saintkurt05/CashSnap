import Foundation

/// When each account was last confirmed to match its real balance. A check lasts for the calendar
/// month it was made in. It is a reminder, not a record, so it lives in UserDefaults and not in the ledger.
struct ReconcileChecks: RawRepresentable, Equatable {
    static let storageKey = "reconcileChecks"
    private var dates: [String: Date] = [:]

    init() {}

    init?(rawValue: String) {
        guard let dates = try? JSONDecoder().decode([String: Date].self, from: Data(rawValue.utf8)) else { return nil }
        self.dates = dates
    }

    var rawValue: String {
        (try? JSONEncoder().encode(dates)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Nil once the month it was made in is over.
    func date(for accountID: UUID, now: Date = .now, calendar: Calendar = .current) -> Date? {
        dates[accountID.uuidString].flatMap { calendar.isDate($0, equalTo: now, toGranularity: .month) ? $0 : nil }
    }

    /// Also drops checks from earlier months, so accounts that are gone don't pile up.
    mutating func mark(_ accountID: UUID, now: Date = .now, calendar: Calendar = .current) {
        dates = dates.filter { calendar.isDate($0.value, equalTo: now, toGranularity: .month) }
        dates[accountID.uuidString] = now
    }

    mutating func clear(_ accountID: UUID) { dates[accountID.uuidString] = nil }
}
