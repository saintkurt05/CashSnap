import Foundation
import SwiftData

/// Logs auto-log bills that have fallen due. Safe to run at any time.
///
/// Not a background `@ModelActor`: its saves leave balances on screen stale, and it can race "Log now" into paying a bill twice.
@MainActor
struct RecurringBillProcessor {
    let context: ModelContext

    init(context: ModelContext) { self.context = context }

    /// Returns how many payments were added. `rate` must be a published rate, never a sample;
    /// without one, dollar bills wait for a later run.
    @discardableResult
    func run(rate: Decimal?, now: Date = .now) -> Int {
        let before = rowCount
        LedgerService(context: context).logAutomaticBills(rate: rate, now: now)
        return rowCount - before
    }

    private var rowCount: Int { (try? context.fetchCount(FetchDescriptor<Transaction>())) ?? 0 }
}
