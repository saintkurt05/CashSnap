import SwiftData
import SwiftUI

/// An account about to be deleted, and what that would affect. Plain values, since the dialog can outlive the account.
struct AccountRemoval {
    let account: Account
    let name: String
    let isArchived: Bool
    let links: AccountLinks

    @MainActor
    init(_ account: Account, in context: ModelContext) throws {
        self.account = account
        name = account.name
        isArchived = account.isArchived
        links = try AccountLifecycleService(context: context).links(of: account)
    }

    /// No amounts here: a dialog can't hide them in Privacy Mode.
    var message: String {
        var lines: [String] = []
        if !links.isEmpty { lines.append("\(links.summary).") }
        if links.pockets > 0 { lines.append(links.pockets == 1 ? "Its pocket is deleted too." : "Its \(links.pockets) pockets are deleted too.") }
        if removesTransactions, links.shared > 0 {
            lines.append("\(links.shared.formatted()) \(links.shared == 1 ? "transaction always stays" : "transactions always stay"), because other balances depend on \(links.shared == 1 ? "it" : "them").")
        }
        lines.append("Deleting can’t be undone.")
        return lines.joined(separator: " ")
    }

    var removesTransactions: Bool { links.transactions > links.shared }
}

extension View {
    /// Asks how to delete an account, or only whether to when nothing is linked to it. `onDone` runs once it is archived or deleted.
    func confirmsRemoval(of removal: Binding<AccountRemoval?>, onDone: @escaping () -> Void = {}) -> some View {
        modifier(AccountRemovalConfirmation(removal: removal, onDone: onDone))
    }
}

private struct AccountRemovalConfirmation: ViewModifier {
    @Binding var removal: AccountRemoval?
    let onDone: () -> Void
    @State private var errorMessage: String?
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Delete \(removal?.name ?? "this account")?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                                titleVisibility: .visible, presenting: removal) { removal in
                if removal.links.isEmpty {
                    Button("Delete", role: .destructive) { perform { try $0.delete(removal.account) } }
                } else {
                    if !removal.isArchived { Button("Archive instead (recommended)") { perform { try $0.archive(removal.account) } } }
                    Button("Delete account, keep history", role: .destructive) { perform { try $0.delete(removal.account) } }
                    if removal.removesTransactions {
                        Button("Delete account and its transactions", role: .destructive) { perform { try $0.delete(removal.account, history: .remove) } }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
            .alert("Nothing was changed", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
    }

    private func perform(_ work: (AccountLifecycleService) throws -> Void) {
        do {
            try withAnimation { try work(AccountLifecycleService(context: context)) }
            Platform.playSuccess()
            onDone()
        } catch { errorMessage = error.localizedDescription }
    }
}
