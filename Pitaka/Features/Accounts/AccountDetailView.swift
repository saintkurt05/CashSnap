import SwiftData
import SwiftUI

/// One account's card with its own activity below.
struct AccountDetailView: View {
    let account: Account
    @State private var removal: Transaction?
    @State private var edit: EntryEdit?

    var body: some View {
        let rows = account.allTransactions
        GroupedList {
            Group {
                // A header, because a row would cut the card to the list's own corner shape.
                Section {} header: {
                    AccountCardView(content: AccountCardContent(account: account)).textCase(nil).listRowInsets(EdgeInsets())
                }
                Section(muted: "Activity") {
                    if rows.isEmpty {
                        Text("Nothing logged here yet.").foregroundStyle(AppTheme.muted)
                    }
                    ForEach(rows) { TransactionRow(transaction: $0, account: account).tapToEdit($0, with: $edit).asksIfOwnTransfer($0).asksIfRepayment($0).swipeToRemove($0, asking: $removal) }
                }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle(account.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmsRemoval(of: $removal)
        .editsEntries($edit)
    }
}

#Preview("Activity: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 700)) {
    ModesPreview { PreviewContainer { FirstAccountPreview() } }
}

private struct FirstAccountPreview: View {
    @Query(filter: #Predicate<Account> { $0.parent == nil }, sort: \Account.sortOrder) private var accounts: [Account]
    var body: some View { NavigationStack { if let account = accounts.last { AccountDetailView(account: account) } } }
}
