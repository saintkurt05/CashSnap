import Foundation

/// Finds who sent a payment, by the name a bank message shows.
enum DebtMatcher {
    static func isSame(_ a: String, _ b: String) -> Bool { a.trimmed.compare(b.trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }

    /// The whole name must match a person or one of their other names. Failing that, "Juan" may stand for
    /// "JUAN DELA CRUZ" when nobody else fits. Two possible people mean no answer.
    @MainActor
    static func person(for sender: String, in people: [DebtPerson]) -> DebtPerson? {
        guard !sender.contains(where: { "•*".contains($0) }) else { return nil }
        let words = OwnAccounts.nameWords(sender)
        guard !words.isEmpty else { return nil }
        let active = people.filter { !$0.isArchived }
        let exact = active.filter { person in ([person.displayName] + person.matchAliases).contains { OwnAccounts.nameWords($0) == words } }
        if !exact.isEmpty { return exact.count == 1 ? exact.first : nil }
        let partial = active.filter { person in
            let name = OwnAccounts.nameWords(person.displayName)
            return !name.isEmpty && words.starts(with: name)
        }
        return partial.count == 1 ? partial.first : nil
    }

    /// Someone who still owes you.
    @MainActor
    static func debtor(for sender: String, in people: [DebtPerson]) -> DebtPerson? {
        person(for: sender, in: people.filter { $0.remaining(.owedToMe) > 0 })
    }
}
