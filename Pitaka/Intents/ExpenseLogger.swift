import AppIntents
import SwiftData

/// What `LogExpenseIntent` does, apart from talking to the system, so tests can run it.
@MainActor
struct ExpenseLogger {
    let context: ModelContext
    var defaults = UserDefaults.standard

    static func sharedContext() throws -> ModelContext {
        guard case let .success(container) = AppStore.shared else { throw LogExpenseError.ledgerUnavailable }
        return container.mainContext
    }

    /// Saves the expense and returns what to say about it. Without an account, uses the one Quick Log would offer.
    func log(_ amount: Decimal, categoryID: String, accountID: UUID? = nil, note: String? = nil) throws -> String {
        guard let category = Category.find(categoryID), category.kind == .expense else { throw LogExpenseError.categoryMissing }
        guard let account = try account(accountID, categoryID: categoryID) else {
            throw accountID == nil ? LogExpenseError.noAccount : LogExpenseError.accountMissing
        }
        do {
            try LedgerService(context: context).save(TransactionDraft(type: .expense, amount: amount, account: account, categoryID: categoryID, note: note ?? ""))
        } catch let error as LedgerError {
            throw LogExpenseError.refused(error)
        } catch {
            // Otherwise the unsaved row could still be written later, after the person was told it failed.
            context.rollback()
            throw LogExpenseError.notSaved
        }
        return hidesDetails ? "Logged an expense under \(category.name)." : "Logged \(Format.money(amount)) under \(category.name) from \(account.name)."
    }

    /// The question to ask when an amount arrives in another currency, or nil when it's already in the base one.
    func currencyQuestion(for amount: Decimal, code: String) -> String? {
        let base = AppDefaults.baseCurrencyCode
        guard code.caseInsensitiveCompare(base) != .orderedSame else { return nil }
        return hidesDetails ? "CashSnap keeps amounts in \(base). Log this number as \(base), without converting it?"
            : "CashSnap keeps amounts in \(base). Log this as \(Format.money(amount)), without converting it?"
    }

    private func account(_ id: UUID?, categoryID: String) throws -> Account? {
        let accounts = try context.fetch(FetchDescriptor<Account>())
        if let id { return accounts.postable.first { $0.id == id } }
        let newestFirst = [SortDescriptor(\Transaction.date, order: .reverse), SortDescriptor(\Transaction.createdAt, order: .reverse)]
        return AccountSuggestion.account(for: .expense, categoryID: categoryID, history: try context.fetch(FetchDescriptor(sortBy: newestFirst)), accounts: accounts)
    }

    /// The answer can be read aloud or shown on a locked screen.
    private var hidesDetails: Bool { defaults.bool(forKey: AppLock.storageKey) || defaults.bool(forKey: PrivacyMode.storageKey) }
}

enum LogExpenseError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case ledgerUnavailable, categoryMissing, noAccount, accountMissing, notSaved
    case refused(LedgerError)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .ledgerUnavailable: "Your ledger couldn’t be opened. Open CashSnap to see what’s wrong."
        case .categoryMissing: "That category no longer exists. Choose another one."
        case .noAccount: "Add an account in CashSnap first."
        case .accountMissing: "That account can’t be used anymore. Choose another one."
        case .notSaved: "The expense wasn’t saved. Open CashSnap and log it there."
        case let .refused(error): "\(error.localizedDescription)"
        }
    }
}
