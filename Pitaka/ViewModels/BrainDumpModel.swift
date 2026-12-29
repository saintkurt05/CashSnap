import Foundation
import Observation

/// The brain dump: what was typed, what was read from it, and what gets saved.
@MainActor
@Observable
final class BrainDumpModel {
    enum Stage { case writing, reading, review }

    var text = ""
    private(set) var stage = Stage.writing
    private(set) var drafts: [ExpenseDraft] = []
    private(set) var unparsed: [String] = []
    var message: String?

    private var isWaiting = false
    private let router: BrainDumpRouter
    private var accounts: [Account] = []
    /// Newest first.
    private var history: [Transaction] = []

    init(model: (any EntrySuggesting)? = AppConfiguration.makeLanguageModel()) { router = BrainDumpRouter(model: model) }

    func prepare(accounts: [Account], history: [Transaction]) {
        self.accounts = accounts.postable
        self.history = history.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
    }

    func warmUp() async { await router.prepare(for: context()) }

    // MARK: Reading

    var canRead: Bool { !text.trimmed.isEmpty && stage == .writing }

    func read() async {
        guard canRead else { return }
        message = nil
        stage = .reading
        let result = await router.parse(text, in: context())
        guard !Task.isCancelled else { stage = .writing; return }
        guard !result.drafts.isEmpty else {
            message = "No amounts found. Try something like “300 grab, 200 lunch gcash”."
            stage = .writing
            return
        }
        drafts = result.drafts.map(filled)
        unparsed = result.unparsedSegments
        stage = .review
    }

    /// Messages found in a screenshot. The screen reads them as soon as it appears.
    func open(_ messages: [String]) {
        text = ([text.trimmed].filter { !$0.isEmpty } + messages).joined(separator: "\n\n")
        backToText()
        isWaiting = true
    }

    func readIfWaiting() async {
        guard isWaiting else { return }
        isWaiting = false
        await read()
    }

    func backToText() { stage = .writing; message = nil }

    private func context() -> BrainDumpContext {
        // The institution's own name stands for the pocket you spend from.
        var claimed: Set<UUID> = []
        let places = accounts.sorted { $0.isSpendable && !$1.isSpendable }.map { account in
            let parent = account.parent.flatMap { claimed.insert($0.id).inserted ? $0.name : nil }
            let names = [account.name, parent].compactMap { $0 }
            return BrainDumpContext.Place(name: account.name, aliases: names.dropFirst() + names.flatMap { AppDefaults.accountNicknames[$0] ?? [] }, isCash: account.kind == .cash,
                                          identifiers: OwnAccounts().identifiers(for: account))
        }
        var remembered: [String: String] = [:]
        for row in history where !row.note.isEmpty && remembered[row.note.lowercased()] == nil { remembered[row.note.lowercased()] = row.categoryID }
        return BrainDumpContext(places: places, remembered: remembered)
    }

    /// An entry that names no account uses the one Quick Log would offer.
    private func filled(_ draft: ExpenseDraft) -> ExpenseDraft {
        var draft = draft
        if draft.suggestedAccountName == nil, draft.type != "transfer", draft.referenceNumber == nil {
            draft.suggestedAccountName = AccountSuggestion.account(for: draft.type == "income" ? .income : .expense, categoryID: draft.suggestedCategory,
                                                                  history: history, accounts: accounts)?.name
        }
        draft.date = draft.date ?? Calendar.current.date(byAdding: .day, value: -draft.daysAgo, to: .now)
        return draft
    }

    // MARK: Review

    /// Replaces an entry after someone has looked at it.
    func update(_ draft: ExpenseDraft) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        drafts[index] = draft
        drafts[index].needsAttention = false
        message = nil
    }

    func remove(_ draft: ExpenseDraft) {
        drafts.removeAll { $0.id == draft.id }
        message = nil
        if drafts.isEmpty { stage = .writing }
    }

    /// What stops an entry from being saved.
    func problem(_ draft: ExpenseDraft) -> String? {
        if draft.amount <= 0 { return "Enter an amount" }
        if account(draft.suggestedAccountName) == nil { return draft.type == "transfer" ? "Choose where it came from" : "Choose an account" }
        if draft.type == "transfer" {
            guard let to = account(draft.suggestedDestinationName) else { return "Choose where it goes" }
            if to.name == draft.suggestedAccountName { return "Choose two different accounts" }
        }
        return nil
    }

    /// Worth a second look, though it can be saved.
    func warning(_ draft: ExpenseDraft) -> String? {
        if isRepeated(draft) { return "Already logged" }
        return draft.needsAttention ? "Check this one" : nil
    }

    private func isRepeated(_ draft: ExpenseDraft) -> Bool {
        guard let reference = draft.referenceNumber, !reference.isEmpty else { return false }
        func isSame(_ other: String?) -> Bool { PaymentReference.canonical(other ?? "") == PaymentReference.canonical(reference) }
        return history.contains { isSame($0.referenceNumber) } || drafts.contains { $0.id != draft.id && isSame($0.referenceNumber) }
    }

    var canSave: Bool { !drafts.isEmpty && drafts.allSatisfy { problem($0) == nil } }
    /// Money leaving, fees included. Transfers only count their fee.
    var spent: Decimal { drafts.reduce(0) { $0 + ($1.type == "expense" ? $1.amount : 0) + ($1.type == "income" ? 0 : $1.fee ?? 0) } }

    var accountNames: [String] { accounts.map(\.name) }
    private func account(_ name: String?) -> Account? { accounts.first { $0.name == name } }

    /// True when everything is done. What couldn't be read goes back into the text, never lost.
    func save(with ledger: LedgerService) -> Bool {
        guard canSave else { return false }
        do {
            try ledger.saveTogether(drafts.map { draft in
                let type: TransactionType = draft.type == "transfer" ? .transfer : draft.type == "income" ? .income : .expense
                return TransactionDraft(type: type, amount: draft.amount, date: min(draft.date ?? .now, .now), account: account(draft.suggestedAccountName),
                                        destinationAccount: type == .transfer ? account(draft.suggestedDestinationName) : nil,
                                        categoryID: type == .transfer || draft.suggestedCategory.isEmpty ? nil : draft.suggestedCategory,
                                        feeAmount: type == .income ? nil : draft.fee, note: draft.note ?? draft.title, referenceNumber: draft.referenceNumber ?? "")
            })
        } catch {
            message = error.localizedDescription
            return false
        }
        let count = drafts.count
        drafts = []
        guard !unparsed.isEmpty else { return true }
        text = unparsed.joined(separator: "\n")
        unparsed = []
        stage = .writing
        message = "Saved \(count). This part couldn’t be read, so fix it or leave it out."
        return false
    }
}
