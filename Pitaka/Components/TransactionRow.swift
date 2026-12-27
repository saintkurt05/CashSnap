import SwiftData
import SwiftUI

/// One ledger row. Give it the account whose list it is in, so a transfer shows as money in or out.
struct TransactionRow: View {
    let transaction: Transaction
    var account: Account?

    private var change: Decimal? {
        if let account { return account.change(from: transaction) }
        // A transfer, or a coin trade with no linked account, didn't change what you hold in accounts.
        return transaction.type == .transfer || transaction.account == nil ? nil : transaction.sourceAccountDelta
    }
    /// Money arriving from another account had its fee paid there.
    private var fee: Decimal {
        guard let account else { return transaction.feeInBase }
        return transaction.account?.id == account.id || transaction.account?.parent?.id == account.id ? transaction.feeInBase : 0
    }
    private var detail: String {
        let isNamedInTitle = transaction.type == .transfer || transaction.type == .adjustment
        return [isNamedInTitle || transaction.account?.id == account?.id ? nil : transaction.account?.name,
                transaction.date.formatted(.dateTime.month(.abbreviated).day())].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            // A payment outlives its bill. It then gets the plain bill icon.
            if let bill = transaction.bill {
                SubscriptionLogoBadge(badge: bill.badge)
            } else {
                IconTile(symbolName: Category.find(transaction.categoryID)?.symbolName ?? transaction.type.symbolName)
            }
            AdaptiveRow {
                Text(transaction.title)
                Text(detail).font(.subheadline).foregroundStyle(AppTheme.muted)
            } trailing: {
                // Spending is ordinary, so only money coming in gets a color.
                Text(change.map(Format.moneySigned) ?? Format.money(transaction.amount))
                    .foregroundStyle((change ?? 0) > 0 ? AppTheme.gain : .primary).privacyMasked()
                if fee > 0 {
                    Text("Fee \(Format.money(fee))").font(.footnote).foregroundStyle(AppTheme.muted).privacyMasked()
                }
            }
            .monospacedDigit()
            .rowSeparatorStartsHere()
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Swipe to delete, asking first. `onDelete` and a destructive role both make the list drop the row
    /// before the answer, which can crash when the row is then really deleted.
    func swipeToRemove(_ row: Transaction, asking removal: Binding<Transaction?>) -> some View {
        swipeActions(edge: .trailing) { Button("Delete", systemImage: "trash") { removal.wrappedValue = row }.tint(.red) }
    }

    /// Asks before deleting a ledger row, and explains a refusal, such as a buy whose coins were since sold.
    func confirmsRemoval(of transaction: Binding<Transaction?>) -> some View { modifier(RemovalConfirmation(transaction: transaction)) }
}

private struct RemovalConfirmation: ViewModifier {
    @Binding var transaction: Transaction?
    @Environment(\.modelContext) private var context
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .alert("Delete this entry?", isPresented: Binding(get: { transaction != nil }, set: { if !$0 { transaction = nil } }), presenting: transaction) { row in
                Button("Delete", role: .destructive) {
                    do { try LedgerService(context: context).delete(row) } catch { errorMessage = error.localizedDescription }
                }
            } message: { row in
                Text(row.linkID == nil ? "“\(row.title)” is removed and balances update. This can’t be undone."
                     : "Both halves of this conversion are removed. This can’t be undone.")
            }
            .alert("Couldn’t delete", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {} message: { Text(errorMessage ?? "") }
    }
}
