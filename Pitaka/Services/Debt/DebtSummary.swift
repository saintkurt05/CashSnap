import Foundation

/// Unpaid IOUs in one direction, by person. Never part of Safe to spend.
@MainActor
struct DebtSummary {
    struct Person: Identifiable {
        let person: DebtPerson
        let entries: [DebtEntry]
        let remaining: Decimal
        let paid: Decimal
        /// When the oldest unpaid entry began.
        let since: Date
        /// The most overdue entry's days, or nil.
        let daysOverdue: Int?

        var id: UUID { person.id }
        /// Share already paid, from 0 to 1.
        var progress: Decimal { remaining + paid > 0 ? paid / (remaining + paid) : 0 }
    }

    /// Overdue first, then the longest waiting.
    let people: [Person]
    let total: Decimal
    let entryCount: Int
    let overdueCount: Int

    init(_ people: [DebtPerson], _ direction: DebtDirection = .owedToMe, now: Date = .now, calendar: Calendar = .current) {
        self.people = people.compactMap { person in
            let entries = person.open(direction)
            guard let first = entries.first else { return nil }
            return Person(person: person, entries: entries, remaining: entries.reduce(0) { $0 + $1.remainingAmount }, paid: entries.reduce(0) { $0 + $1.paidAmount },
                          since: first.dateLent, daysOverdue: entries.compactMap { $0.daysOverdue(now: now, calendar: calendar) }.max())
        }.sorted { ($0.daysOverdue ?? 0, $1.since, $1.person.displayName) > ($1.daysOverdue ?? 0, $0.since, $0.person.displayName) }
        total = self.people.reduce(0) { $0 + $1.remaining }
        let all = self.people.flatMap(\.entries)
        entryCount = all.count
        overdueCount = all.count { $0.daysOverdue(now: now, calendar: calendar) != nil }
    }
}

extension DebtEntry {
    /// A friendly nudge to edit and send yourself. Nothing is ever sent automatically.
    var reminder: String {
        let what = reason.isEmpty ? "" : " for \(reason)"
        let progress = paidAmount > 0 ? " (paid \(Format.moneyShort(paidAmount)), remaining \(Format.moneyShort(remainingAmount)))" : ""
        return "Hey \(person?.displayName ?? "there"), friendly reminder lang on the \(Format.moneyShort(principalAmount))\(paidAmount > 0 ? " balance" : "")\(what)\(progress). Let me know when you’re ready! 🙏"
    }
}
