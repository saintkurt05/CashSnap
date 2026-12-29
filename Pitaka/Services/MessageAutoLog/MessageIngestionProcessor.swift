import Foundation
import SwiftData

/// Logs a bank message without asking. It fills in the same model as the logging sheet, so a message and a
/// screenshot of the same payment always agree. On the main actor, because only `LedgerService` writes to the ledger.
@MainActor
struct MessageIngestionProcessor {
    let context: ModelContext
    var own = OwnAccounts()
    var parser = BankMessageParser()

    /// What a message means, before anything is saved.
    enum Reading {
        case entry(Entry)
        /// Already in the ledger, by reference, or as the arriving half of a transfer.
        case duplicate(Transaction)
        case ignored
        case unclear
    }

    struct Entry {
        fileprivate let model: QuickLogModel
        let receipt: ParsedReceipt
        let ownership: OwnAccounts.Verdict
        /// Income already logged that looks like the arriving half of this transfer.
        let countedTwice: Bool

        @MainActor var type: TransactionType { model.mode == .transfer ? .transfer : model.mode == .income ? .income : .expense }
        @MainActor var amount: Decimal { model.amount }
        @MainActor var fee: Decimal { model.feeAmount }
        @MainActor var source: Account? { model.account }
        @MainActor var destination: Account? { model.destination }
        @MainActor var date: Date { model.date }
        @MainActor var name: String { model.note }
    }

    enum Outcome {
        case logged(Transaction, Entry)
        case duplicate, ignored, unclear
    }

    // MARK: Reading

    func read(_ message: String, bank: ParsedReceipt.Provider? = nil) throws -> Reading {
        let receipt: ParsedReceipt
        switch parser.parse(message, bank: bank) {
        case .ignored: return .ignored
        case .unclear: return .unclear
        case let .payment(found): receipt = found
        }
        let history = try context.fetch(FetchDescriptor<Transaction>())
        let model = QuickLogModel(own: own)
        model.prepare(accounts: try context.fetch(FetchDescriptor<Account>()), history: history, assets: [], fx: nil)
        model.apply(receipt)
        if let earlier = model.loggedBefore { return .duplicate(earlier) }
        // A guess is fine on a sheet someone checks, but not here.
        guard receipt.provider != .unknown, !model.receiptAccountIsMissing else { return .unclear }
        let ownership = model.ownership
        if model.mode == .transfer, receipt.cashIn == nil, ownership != .mine { model.select(.expense) }
        if model.mode != .transfer, model.categoryID == nil {
            guard let fallback = model.categories.last else { return .unclear }
            model.select(categoryID: fallback.id)
        }
        guard model.missing == nil, let account = model.mode == .income ? model.account : model.destination ?? model.account else { return .unclear }
        // Your own transfer is announced twice: by the bank it left and by the wallet it reached.
        func isOtherHalf(_ row: Transaction) -> Bool { row.amount == model.amount && abs(row.date.timeIntervalSince(model.date)) < 86_400 }
        if model.mode == .income, let transfer = history.first(where: { $0.type == .transfer && $0.destinationAccount?.id == account.id && isOtherHalf($0) }) {
            return .duplicate(transfer)
        }
        // Or you already recorded this person paying you back.
        if model.mode == .income, let repaid = try history.first(where: { try $0.type == .loanRepayment && $0.account?.id == account.id && $0.referenceNumber.isEmpty && isOtherHalf($0) && isRepayment($0, from: model.note) }) {
            return .duplicate(repaid)
        }
        let countedTwice = model.mode == .transfer && history.contains { $0.type == .income && $0.account?.id == account.id && isOtherHalf($0) }
        return .entry(Entry(model: model, receipt: receipt, ownership: ownership, countedTwice: countedTwice))
    }

    // MARK: Logging

    func ingest(_ message: String, bank: ParsedReceipt.Provider? = nil) throws -> Outcome {
        switch try read(message, bank: bank) {
        case .ignored: return .ignored
        case .unclear: return .unclear
        case .duplicate: return .duplicate
        case let .entry(entry):
            guard entry.model.save(with: LedgerService(context: context)), let row = entry.model.saved else {
                // Otherwise the unsaved row could still be written later, after the person was told it failed.
                context.rollback()
                return .unclear
            }
            if entry.type == .expense, entry.ownership == .unknown, let wallet = entry.model.receiptDestination { own.ask(about: row.id, destination: wallet.id) }
            askAboutRepayment(row)
            return .logged(row, entry)
        }
    }

    /// Removes the one row, which gives the money back to every account it touched.
    func undo(_ id: UUID) throws {
        guard let row = try context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id })).first else { return }
        try LedgerService(context: context).delete(row)
        own.ask(about: id, destination: nil)
        own.askRepayment(about: id, person: nil)
    }

    /// Offers to apply money that arrived to what its sender owes. Never applies it by itself.
    func askAboutRepayment(_ row: Transaction) {
        guard row.type == .income, let people = try? context.fetch(FetchDescriptor<DebtPerson>()),
              let person = DebtMatcher.debtor(for: row.note, in: people) else { return }
        own.askRepayment(about: row.id, person: person.id)
    }

    private func isRepayment(_ row: Transaction, from sender: String) throws -> Bool {
        let id = row.debtEntryID
        guard id != nil, let person = try context.fetch(FetchDescriptor<DebtEntry>()).first(where: { $0.id == id })?.person else { return false }
        return DebtMatcher.person(for: sender, in: [person]) != nil
    }

    /// Turns an expense into the transfer it really was. Amount, fee, date and reference stay.
    func convertToTransfer(_ row: Transaction, destination id: UUID) throws {
        guard row.type == .expense, let destination = try context.fetch(FetchDescriptor<Account>()).postable.first(where: { $0.id == id }) else { return }
        try LedgerService(context: context).save(TransactionDraft(type: .transfer, amount: row.amount, date: row.date, account: row.account, destinationAccount: destination,
                                                                  feeAmount: row.feeAmount, feeCurrency: row.feeCurrency, note: row.note, tags: row.tags,
                                                                  referenceNumber: row.referenceNumber), editing: row)
        own.ask(about: row.id, destination: nil)
    }
}

extension MessageIngestionProcessor.Entry {
    /// "Transfer • ₱500.00 Landbank → GCash (+₱15 fee)"
    @MainActor var summary: String {
        func short(_ account: Account?) -> String { (account?.parent ?? account)?.name ?? "" }
        let cost = fee > 0 ? " (+\(Format.moneyShort(fee)) fee)" : ""
        let main = switch type {
        case .transfer: "Transfer • \(Format.money(amount)) \(short(source)) → \(short(destination))\(cost)"
        case .income: "\(short(source)) • +\(Format.money(amount))\(name.isEmpty ? "" : " from \(name)")"
        default: "\(short(source)) • -\(Format.money(amount))\(name.isEmpty ? "" : " to \(name)")\(cost)"
        }
        return countedTwice ? "\(main). The same amount is also logged as income, so check for a duplicate." : main
    }
}
