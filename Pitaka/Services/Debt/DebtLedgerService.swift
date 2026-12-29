import Foundation
import SwiftData

/// Everything the IOU form can set.
struct DebtDraft {
    var direction = DebtDirection.owedToMe
    var personName = ""
    var contactIdentifier: String?
    var amount: Decimal = 0
    var reason = ""
    var date = Date.now
    var dueDate: Date?
    /// Nil records the debt only, for money that already left the balance.
    var account: Account?
    var notes = ""
}

/// Someone's part of a bill you paid.
struct DebtShare: Equatable {
    var name: String
    var amount: Decimal
}

/// Lending, splitting, repaying and writing off. Ledger rows still go through `LedgerService`, and each action is
/// one save, so an IOU and its row can never disagree.
@MainActor
struct DebtLedgerService {
    let context: ModelContext
    private var ledger: LedgerService { LedgerService(context: context) }

    // MARK: Lending and splitting

    /// Adds an IOU, or corrects one together with the row it came from.
    @discardableResult
    func save(_ draft: DebtDraft, editing existing: DebtEntry? = nil) throws -> DebtEntry {
        let name = draft.personName.trimmed
        guard !name.isEmpty else { throw LedgerError.nameRequired }
        guard draft.amount > 0 else { throw LedgerError.amountRequired }
        let paid = existing?.paidAmount ?? 0
        guard draft.amount >= paid else { throw LedgerError.belowPaid(paid) }
        let source = try row(existing?.sourceTransactionID)
        let type: TransactionType = draft.direction == .owedToMe ? .loanGiven : .borrowed
        let reason = draft.reason.trimmed
        let rowDraft = TransactionDraft(type: type, amount: draft.amount, date: draft.date, account: draft.account, feeAmount: source?.feeAmount,
                                        note: Self.note(name, reason), tags: source?.tags ?? [], referenceNumber: source?.referenceNumber ?? "")

        return try inOneSave {
            let entry = existing ?? DebtEntry(direction: draft.direction, principalAmount: draft.amount, reason: reason, dateLent: draft.date)
            if existing == nil { context.insert(entry) }
            if let source, let portion = source.debtPortion {
                // A share of a bill: the bill keeps its amount, account and date.
                let owed = portion - entry.principalAmount + draft.amount
                guard owed <= source.amount else { throw LedgerError.sharesTooLarge(total: source.amount) }
                source.debtPortion = owed
            } else {
                if draft.account != nil {
                    entry.sourceTransactionID = try ledger.write(rowDraft, to: source, debtEntryID: entry.id).id
                } else if let source {
                    context.delete(source)
                    entry.sourceTransactionID = nil
                }
                entry.fundingAccountID = draft.account?.id
                entry.dateLent = draft.date
            }
            entry.principalAmount = draft.amount
            entry.reason = reason
            entry.promisedDueDate = draft.dueDate
            entry.notes = draft.notes.trimmed.isEmpty ? nil : draft.notes.trimmed
            entry.person = try person(named: name, contactIdentifier: draft.contactIdentifier)
            refresh(entry)
            return entry
        }
    }

    /// Logs a bill you paid for several people. The whole amount leaves the account, but only your share is spending.
    @discardableResult
    func split(_ expense: TransactionDraft, shares: [DebtShare]) throws -> Transaction {
        guard expense.type == .expense else { throw LedgerError.notEditable }
        guard shares.allSatisfy({ !$0.name.trimmed.isEmpty }) else { throw LedgerError.nameRequired }
        guard !shares.isEmpty, shares.allSatisfy({ $0.amount > 0 }) else { throw LedgerError.amountRequired }
        let owed = shares.reduce(0) { $0 + $1.amount }
        guard owed <= expense.amount else { throw LedgerError.sharesTooLarge(total: expense.amount) }
        return try inOneSave {
            let row = try ledger.write(expense)
            row.debtPortion = owed
            let reason = expense.note.trimmed.isEmpty ? Category.find(expense.categoryID)?.name ?? "" : expense.note.trimmed
            for share in shares {
                let entry = DebtEntry(principalAmount: share.amount, reason: reason, dateLent: expense.date)
                context.insert(entry)
                entry.fundingAccountID = expense.account?.id
                entry.sourceTransactionID = row.id
                entry.person = try person(named: share.name.trimmed)
                if row.debtEntryID == nil { row.debtEntryID = entry.id }
            }
            return row
        }
    }

    // MARK: Repaying

    /// `account` is where the money arrived, or for something you owe, where it came from. Nil records it only.
    @discardableResult
    func repay(_ entry: DebtEntry, amount: Decimal, account: Account?, date: Date = .now, note: String = "") throws -> DebtPayment {
        guard amount > 0 else { throw LedgerError.amountRequired }
        guard !entry.isSettled else { throw LedgerError.nothingOwed }
        guard amount <= entry.remainingAmount else { throw LedgerError.tooMuchPaid(remaining: entry.remainingAmount) }
        return try inOneSave {
            let payment = DebtPayment(amount: amount, date: date)
            if let account {
                let type: TransactionType = entry.direction == .owedToMe ? .loanRepayment : .debtPaid
                payment.transactionID = try ledger.write(TransactionDraft(type: type, amount: amount, date: date, account: account,
                                                                          note: Self.note(entry.person?.displayName ?? "", entry.reason)), debtEntryID: entry.id).id
                payment.receivedAccountID = account.id
            }
            payment.note = note.trimmed.isEmpty ? nil : note.trimmed
            context.insert(payment)
            payment.entry = entry
            refresh(entry)
            return payment
        }
    }

    /// Turns money that already arrived into repayments, oldest IOU first. Anything beyond what was owed stays income.
    func apply(_ row: Transaction, to person: DebtPerson) throws {
        guard row.type == .income, row.debtEntryID == nil else { throw LedgerError.notEditable }
        let open = person.open(.owedToMe)
        guard let first = open.first else { throw LedgerError.nothingOwed }
        try inOneSave {
            var left = row.amount
            for entry in open where left > 0 {
                let part = min(left, entry.remainingAmount)
                let payment = DebtPayment(amount: part, date: row.date)
                payment.receivedAccountID = row.account?.id
                payment.transactionID = row.id
                context.insert(payment)
                payment.entry = entry
                refresh(entry)
                left -= part
            }
            row.debtEntryID = first.id
            if left > 0 {
                row.debtPortion = row.amount - left
            } else {
                row.type = .loanRepayment
                row.categoryID = nil
            }
        }
    }

    // MARK: Closing and removing

    /// Closes an entry without money moving. `false` opens it again.
    func setForgiven(_ isForgiven: Bool, _ entry: DebtEntry) throws {
        try inOneSave {
            entry.isForgiven = isForgiven
            refresh(entry)
        }
    }

    /// Removes an IOU logged by mistake, and gives the money back to its account. A share of a bill becomes your own spending.
    func delete(_ entry: DebtEntry) throws {
        guard entry.payments.isEmpty else { throw LedgerError.debtHasPayments }
        let source = try row(entry.sourceTransactionID)
        guard let source, let portion = source.debtPortion else {
            if let source { try ledger.delete(source) } else { try inOneSave { context.delete(entry) } }
            return
        }
        let siblings = try entries(from: source).filter { $0.id != entry.id }
        try inOneSave {
            source.debtPortion = siblings.isEmpty ? nil : portion - entry.principalAmount
            source.debtEntryID = siblings.first?.id
            context.delete(entry)
        }
    }

    /// Whether this is someone's part of a bill, rather than a loan of its own.
    func isShareOfBill(_ entry: DebtEntry) -> Bool { (try? row(entry.sourceTransactionID))?.debtPortion != nil }

    /// Whether removing this payment keeps its row, because a bank message proves the money arrived.
    func keepsRow(of payment: DebtPayment) -> Bool { (try? row(payment.transactionID))?.map { !$0.referenceNumber.isEmpty } ?? false }

    /// Takes a repayment back. One you typed in leaves its account again; one from a bank message goes back to being income.
    func delete(_ payment: DebtPayment) throws {
        guard let row = try row(payment.transactionID) else {
            try inOneSave { remove([payment]) }
            return
        }
        guard !row.referenceNumber.isEmpty, payment.entry?.direction != .iOwe else { return try ledger.delete(row) }
        let shared = try payments(from: row)
        try inOneSave {
            remove(shared)
            row.type = .income
            row.debtEntryID = nil
            row.debtPortion = nil
        }
    }

    // MARK: People

    func update(_ person: DebtPerson, name: String, aliases: [String], isSuggested: Bool) throws {
        guard !name.trimmed.isEmpty else { throw LedgerError.nameRequired }
        try inOneSave {
            person.displayName = name.trimmed
            person.matchAliases = aliases.map(\.trimmed).filter { !$0.isEmpty }
            person.isArchived = !isSuggested
        }
    }

    /// The person with this name, whatever its case, or a new one.
    private func person(named name: String, contactIdentifier: String? = nil) throws -> DebtPerson {
        let people = try context.fetch(FetchDescriptor<DebtPerson>())
        let person = people.first { contactIdentifier != nil && $0.contactIdentifier == contactIdentifier }
            ?? people.first { DebtMatcher.isSame($0.displayName, name) } ?? {
                let new = DebtPerson(displayName: name)
                context.insert(new)
                return new
            }()
        if let contactIdentifier { person.contactIdentifier = contactIdentifier }
        person.isArchived = false
        return person
    }

    // MARK: Following edits made in Activity

    /// Refuses an edit that would leave an IOU and its row disagreeing.
    func checkEdit(of row: Transaction, to draft: TransactionDraft) throws {
        guard row.debtEntryID != nil else { return }
        guard draft.type == row.type else { throw LedgerError.notEditable }
        if let portion = row.debtPortion {
            guard draft.amount >= portion else { throw LedgerError.belowDebtPortion(portion) }
            return
        }
        if let entry = try entries(from: row).first, draft.amount < entry.paidAmount { throw LedgerError.belowPaid(entry.paidAmount) }
        let payments = try payments(from: row)
        guard draft.amount != row.amount, let payment = payments.first else { return }
        guard payments.count == 1, let entry = payment.entry else { throw LedgerError.notEditable }
        let most = entry.remainingAmount + payment.amount
        guard draft.amount <= most else { throw LedgerError.tooMuchPaid(remaining: most) }
    }

    /// Copies an edited row into the IOU or repayment behind it. The caller saves.
    func follow(_ row: Transaction) throws {
        guard row.debtEntryID != nil else { return }
        for entry in try entries(from: row) {
            entry.fundingAccountID = row.account?.id
            entry.dateLent = row.date
            if row.debtPortion == nil { entry.principalAmount = row.amount }
            refresh(entry)
        }
        let payments = try payments(from: row)
        for payment in payments {
            payment.receivedAccountID = row.account?.id
            payment.date = row.date
            if payments.count == 1, row.debtPortion == nil { payment.amount = row.amount }
            if let entry = payment.entry { refresh(entry) }
        }
    }

    /// Removes what a row being deleted stands for. The caller saves.
    func release(_ row: Transaction) throws {
        guard row.debtEntryID != nil else { return }
        let entries = try entries(from: row)
        guard entries.allSatisfy(\.payments.isEmpty) else { throw LedgerError.debtHasPayments }
        remove(try payments(from: row))
        entries.forEach(context.delete)
    }

    // MARK: Helpers

    private func remove(_ payments: [DebtPayment]) {
        for payment in payments {
            let entry = payment.entry
            payment.entry = nil
            context.delete(payment)
            if let entry { refresh(entry) }
        }
    }

    private func refresh(_ entry: DebtEntry) { entry.isSettled = entry.isForgiven || entry.remainingAmount == 0 }

    private static func note(_ name: String, _ reason: String) -> String { [name, reason].filter { !$0.isEmpty }.joined(separator: ", ") }

    private func row(_ id: UUID?) throws -> Transaction? {
        guard let id else { return nil }
        return try context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id })).first
    }
    private func entries(from row: Transaction) throws -> [DebtEntry] {
        let id: UUID? = row.id
        return try context.fetch(FetchDescriptor<DebtEntry>(predicate: #Predicate { $0.sourceTransactionID == id }, sortBy: [SortDescriptor(\.createdAt)]))
    }
    private func payments(from row: Transaction) throws -> [DebtPayment] {
        let id: UUID? = row.id
        return try context.fetch(FetchDescriptor<DebtPayment>(predicate: #Predicate { $0.transactionID == id }))
    }

    /// All of it reaches the disk, or none of it.
    private func inOneSave<Value>(_ change: () throws -> Value) throws -> Value {
        // Whatever was pending isn't part of this, so a failure here must not undo it.
        if context.hasChanges { try context.commit() }
        do {
            let value = try change()
            try context.commit()
            return value
        } catch {
            context.rollback()
            throw error
        }
    }
}
