import Foundation

/// What the Home Screen widget may know, and no more. The app works it out; the widget never opens the ledger.
/// Without permission to show amounts, `hidden` is all that leaves the app.
enum SafeToSpendGlance: Codable, Equatable, Sendable {
    case hidden
    /// Nothing logged yet.
    case empty
    /// A dollar bill has no exchange rate yet, so any figure would be too high.
    case incomplete
    case known(Figures)

    struct Figures: Codable, Equatable, Sendable {
        /// Left after bills, debts and the buffer. Text, because JSON numbers pass through `Double`.
        let pool: String
        /// The first day it doesn't cover.
        let end: Date
        let currencyCode: String
        /// What the missing money is for, when the pool is below zero.
        let shortNote: String

        var amount: Decimal { Decimal(string: pool, locale: Locale(identifier: "en_US_POSIX")) ?? 0 }
    }

    /// What to show on one day.
    enum Reading: Equatable, Sendable {
        case hidden, empty, outdated
        case pace(perDay: Decimal, left: Decimal, days: Int, lastDay: Date)
        case short(Decimal, note: String)
    }

    /// The same money over the days still left, so the figure stays right past midnight while the app is closed.
    func reading(on now: Date, calendar: Calendar = .current) -> Reading {
        switch self {
        case .hidden: return .hidden
        case .empty: return .empty
        case .incomplete: return .outdated
        case let .known(figures):
            // From noon to noon: where clocks change at midnight, a day can start at 1:00.
            func noon(_ date: Date) -> Date { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date }
            guard let days = calendar.dateComponents([.day], from: noon(now), to: noon(figures.end)).day, days >= 1,
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: figures.end) else { return .outdated }
            if figures.amount < 0 { return .short(Self.whole(-figures.amount, .up), note: figures.shortNote) }
            return .pace(perDay: Self.whole(figures.amount / Decimal(days), .down), left: Self.whole(figures.amount, .down), days: days, lastDay: lastDay)
        }
    }

    var currencyCode: String { if case let .known(figures) = self { figures.currencyCode } else { "" } }

    private static func whole(_ value: Decimal, _ mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var value = value, result = Decimal()
        NSDecimalRound(&result, &value, 0, mode)
        return result
    }
}

/// The one value the app and its widget share, in their App Group.
enum SafeToSpendGlanceStore {
    static let widgetKind = "SafeToSpend"
    private static let key = "safeToSpendGlance"

    static var shared: UserDefaults? {
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String).flatMap { UserDefaults(suiteName: $0) }
    }
    static func load(from defaults: UserDefaults?) -> SafeToSpendGlance? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(SafeToSpendGlance.self, from: $0) }
    }
    /// Returns whether anything changed.
    static func save(_ glance: SafeToSpendGlance, to defaults: UserDefaults?) -> Bool {
        guard let defaults, load(from: defaults) != glance, let data = try? JSONEncoder().encode(glance) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
}
