import Foundation
import SwiftData

/// Invented activity for previews and `-UseSampleData`. It uses whatever accounts, categories
/// and coins AppDefaults defines, so it keeps working after you customise them.
@MainActor
enum SampleData {
    static func install(in context: ModelContext, now: Date = .now) throws {
        guard try context.fetchCount(FetchDescriptor<Transaction>()) == 0 else { return }
        let ledger = LedgerService(context: context)
        func day(_ ago: Int) -> Date { Calendar.current.date(byAdding: .day, value: -ago, to: now) ?? now }

        let institutions = try context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)])).filter { !$0.isPocket }
        let postable = institutions.flatMap { $0.isContainer ? $0.sortedPockets : [$0] }
        let openings = ["2850", "48320.75", "12460.50", "85000", "6915.25", "30000"].compactMap { Decimal(string: $0) }
        for (index, account) in postable.enumerated() {
            try ledger.reconcile(account, actualBalance: openings[index % openings.count], note: "Starting balance", date: day(60))
        }
        let spendable = postable.filter(\.isSpendable)
        guard let first = spendable.first, let last = spendable.last else { return }

        for (index, category) in AppDefaults.categories.enumerated() {
            let isIncome = category.kind == .income
            try ledger.save(TransactionDraft(type: isIncome ? .income : .expense, amount: Decimal(isIncome ? 9_000 : 180 + index * 95),
                                             date: day(index * 2), account: spendable[index % spendable.count], categoryID: category.id))
        }
        if first.id != last.id {
            try ledger.save(TransactionDraft(type: .transfer, amount: 1_500, date: day(3), account: first, destinationAccount: last,
                                             feeAmount: AppDefaults.transferFeePresets.last))
        }

        // Essentials due today and within days, so Bills, upcoming bills and Safe to spend have something to show.
        for (name, category, amount, days) in [("Internet", BillCategory.utilities, 1_699, 0), ("Mobile load", .mobileLoad, 299, 1), ("Rent", .rent, 12_000, 3)] {
            let due = day(-days)
            let bill = RecurringBill(name: name, category: category, amount: Decimal(amount), dueDay: Calendar.current.component(.day, from: due), startDate: now, sortOrder: 100)
            context.insert(bill)
            bill.fundingAccount = last
        }
        try context.save()

        let assets = try context.fetch(FetchDescriptor<AssetHolding>(sortBy: [SortDescriptor(\.sortOrder)]))
        for asset in [assets.first { $0.assetClass == .stablecoin }, assets.first { $0.assetClass == .crypto }].compactMap({ $0 }) {
            let isStable = asset.assetClass == .stablecoin
            try ledger.save(TransactionDraft(type: .cryptoBuy, amount: 2_600, date: day(8), account: last, asset: asset,
                                             assetQuantity: isStable ? 40 : Decimal(string: "0.0008"), feeAmount: 10,
                                             fxRateUsed: 65, marketFXRate: 64, note: isStable ? "P2P" : ""))
        }
    }
}
