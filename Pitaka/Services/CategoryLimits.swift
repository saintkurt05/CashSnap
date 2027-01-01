import Foundation

/// The most you want to spend on a category in one calendar month, in the base currency. A setting, not a record,
/// so it lives in `@AppStorage` as text and syncs with the other settings.
struct CategoryLimits: RawRepresentable, Equatable {
    static let storageKey = "categoryLimits"
    /// `DecimalStorage` text by category id.
    private var amounts: [String: String] = [:]

    init() {}

    init?(rawValue: String) {
        guard let amounts = try? JSONDecoder().decode([String: String].self, from: Data(rawValue.utf8)) else { return nil }
        self.amounts = amounts
    }

    /// Sorted, so the same limits are the same text on every device.
    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(amounts)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Nil when there is none. Zero or less takes a limit away.
    subscript(categoryID: String) -> Decimal? {
        get { amounts[categoryID].map { DecimalStorage.decode($0) }.flatMap { $0 > 0 ? $0 : nil } }
        set { amounts[categoryID] = newValue.flatMap { $0 > 0 ? DecimalStorage.encode($0) : nil } }
    }

    /// One line for each limited category, in the order of `AppDefaults.categories`.
    func budgets(_ transactions: [Transaction], month: Date = .now, calendar: Calendar = .current) -> [CategoryBudget] {
        guard !amounts.isEmpty else { return [] }
        let spent = Self.spent(transactions.inMonth(of: month, calendar: calendar))
        return AppDefaults.categories.filter { $0.kind == .expense }.compactMap { category in
            self[category.id].map { CategoryBudget(category: category, limit: $0, spent: spent[category.id] ?? 0) }
        }
    }

    /// Your own share of each expense, as in `MonthReview`: no bills or fees, and unknown categories count as Other.
    private static func spent(_ rows: [Transaction]) -> [String: Decimal] {
        rows.filter { $0.type == .expense }.reduce(into: [:]) { $0[Category.find($1.categoryID)?.id ?? "other", default: 0] += $1.ownAmount }
    }
}

struct CategoryBudget: Identifiable, Equatable {
    let category: Category
    let limit: Decimal
    let spent: Decimal

    var id: String { category.id }
    /// Negative once over the limit.
    var left: Decimal { limit - spent }
    var isOver: Bool { left < 0 }
}
