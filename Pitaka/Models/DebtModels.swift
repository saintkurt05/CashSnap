import Foundation
import SwiftData

/// Who owes whom. Raw values are stored: never rename one.
enum DebtDirection: String, CaseIterable, Identifiable, Sendable {
    case owedToMe, iOwe
    var id: String { rawValue }
}

/// Someone you lend to, split with or borrow from.
@Model
final class DebtPerson {
    @Attribute(.unique) var id: UUID
    var displayName: String
    /// Other names a bank message may use, such as "JUAN DELA CRUZ".
    var matchAliases: [String] = []
    var contactIdentifier: String?
    var isArchived: Bool = false
    var createdAt: Date = Date.now
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""
    @Relationship(deleteRule: .cascade, inverse: \DebtEntry.person) var entries: [DebtEntry] = []

    init(displayName: String) {
        id = UUID()
        self.displayName = displayName
    }

    /// Up to two letters: "Ate Mia" is AM.
    var initials: String { displayName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() }

    /// Unpaid entries, oldest first, which is the order money is applied in.
    func open(_ direction: DebtDirection) -> [DebtEntry] {
        entries.filter { $0.direction == direction && !$0.isSettled }.sorted { ($0.dateLent, $0.createdAt) < ($1.dateLent, $1.createdAt) }
    }
    func remaining(_ direction: DebtDirection) -> Decimal { open(direction).reduce(0) { $0 + $1.remainingAmount } }
}

/// One thing owed: a loan, or someone's share of a bill you paid.
@Model
final class DebtEntry {
    @Attribute(.unique) var id: UUID
    private(set) var directionRaw: String = "owedToMe"
    private(set) var principalAmountRaw: String = "0"
    var reason: String = ""
    var dateLent: Date
    var promisedDueDate: Date?
    /// The account the money left, or for `.iOwe` the one it reached. Nil when only recorded.
    var fundingAccountID: UUID?
    /// The loan's own row, or the shared expense it is part of. Nil when only recorded.
    var sourceTransactionID: UUID?
    var isSettled: Bool = false
    /// Closed without being paid. No account changes.
    var isForgiven: Bool = false
    var notes: String?
    var createdAt: Date = Date.now
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""
    var person: DebtPerson?
    @Relationship(deleteRule: .cascade, inverse: \DebtPayment.entry) var payments: [DebtPayment] = []

    init(direction: DebtDirection = .owedToMe, principalAmount: Decimal, reason: String, dateLent: Date) {
        id = UUID()
        directionRaw = direction.rawValue
        principalAmountRaw = DecimalStorage.encode(principalAmount)
        self.reason = reason
        self.dateLent = dateLent
    }

    var direction: DebtDirection {
        get { DebtDirection(rawValue: directionRaw) ?? .owedToMe }
        set { directionRaw = newValue.rawValue }
    }
    var principalAmount: Decimal {
        get { DecimalStorage.decode(principalAmountRaw) }
        set { principalAmountRaw = DecimalStorage.encode(newValue) }
    }

    var paidAmount: Decimal { payments.reduce(0) { $0 + $1.amount } }
    /// Never below zero.
    var remainingAmount: Decimal { max(0, principalAmount - paidAmount) }
    var sortedPayments: [DebtPayment] { payments.sorted { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) } }
    var title: String { reason.isEmpty ? (direction == .owedToMe ? "Loan" : "Borrowed") : reason }

    /// Whole days past the promised date, or nil. Due today is not overdue.
    func daysOverdue(now: Date = .now, calendar: Calendar = .current) -> Int? {
        guard !isSettled, let promisedDueDate else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: promisedDueDate), to: calendar.startOfDay(for: now)).day ?? 0
        return days > 0 ? days : nil
    }
}

/// One repayment, whole or partial.
@Model
final class DebtPayment {
    @Attribute(.unique) var id: UUID
    private(set) var amountRaw: String = "0"
    var date: Date
    /// May differ from the account the loan came from. Nil when only recorded.
    var receivedAccountID: UUID?
    /// One bank transfer can settle several entries, so payments may share a row.
    var transactionID: UUID?
    var note: String?
    var createdAt: Date = Date.now
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""
    var entry: DebtEntry?

    init(amount: Decimal, date: Date) {
        id = UUID()
        amountRaw = DecimalStorage.encode(amount)
        self.date = date
    }

    var amount: Decimal {
        get { DecimalStorage.decode(amountRaw) }
        set { amountRaw = DecimalStorage.encode(newValue) }
    }
}
