import SwiftData
import SwiftUI

/// Shows exactly how Safe to spend was worked out.
struct SafeToSpendView: View {
    @Environment(MarketStore.self) private var market
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]

    private var spendable: [Account] {
        accounts.postable.filter(\.isSpendable)
    }

    var body: some View {
        let safe = SafeToSpend(accounts: accounts, bills: bills, rate: market.usdRate)
        List {
            Group {
                Section {
                    ForEach(spendable) { account in ValueRow(account.name) { Text(Format.money(account.balance)).privacyMasked() } }
                    ValueRow("Total") { Text(Format.money(safe.spendable)).privacyMasked() }.fontWeight(.semibold)
                } header: { Text("You can spend from").foregroundStyle(AppTheme.muted) } footer: {
                    Text("Savings pockets marked as parked are left out.").foregroundStyle(AppTheme.muted)
                }
                Section {
                    if safe.bills.isEmpty { Text("No unpaid bills left this month").foregroundStyle(AppTheme.muted) }
                    ForEach(safe.bills) { DueBillRow(bill: $0) }
                    if !safe.bills.isEmpty {
                        ValueRow("Total") { Text(Format.money(safe.reserved)).privacyMasked() }.fontWeight(.semibold)
                    }
                } header: { Text("Set aside for bills").foregroundStyle(AppTheme.muted) } footer: {
                    if !safe.uncounted.isEmpty { Text("Bills shown in dollars aren’t in the total: no exchange rate yet.").foregroundStyle(AppTheme.caution) }
                    else if safe.bills.contains(where: { $0.currencyCode != AppDefaults.baseCurrencyCode }) { MarketStatus() }
                }
                Section {
                    ValueRow("Safe to spend") { Text(Format.money(safe.amount)).privacyMasked() }.font(.headline)
                }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("Safe to spend")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview { PreviewContainer { NavigationStack { SafeToSpendView() } } }
