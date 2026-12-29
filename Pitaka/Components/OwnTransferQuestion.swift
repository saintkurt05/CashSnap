import SwiftData
import SwiftUI

extension View {
    /// Under an automatically logged expense that may have gone to your own wallet: one tap makes it a transfer.
    func asksIfOwnTransfer(_ row: Transaction) -> some View { modifier(OwnTransferQuestion(row: row)) }
}

private struct OwnTransferQuestion: ViewModifier {
    let row: Transaction
    @AppStorage(OwnAccounts.questionKey) private var questions = ""
    @Query private var accounts: [Account]
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var failure: String?

    func body(content: Content) -> some View {
        if row.type == .expense, !questions.isEmpty, let id = OwnAccounts.destination(of: row.id, in: questions), let wallet = accounts.first(where: { $0.id == id }) {
            let name = (wallet.parent ?? wallet).name
            VStack(alignment: .leading, spacing: Space.xs) {
                content
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(failure ?? "Was this a transfer to your \(name)?").font(.footnote).foregroundStyle(failure == nil ? AppTheme.muted : AppTheme.caution)
                    HStack(spacing: Space.s) {
                        Button { convert(to: id) } label: { Text("Yes, make it a transfer").frame(minHeight: 30) }
                        Button { OwnAccounts().ask(about: row.id, destination: nil) } label: { Text("No").frame(minHeight: 30) }
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                }
                // Under the row's own text, past its icon.
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : 40 + Space.m)
            }
        } else {
            content
        }
    }

    private func convert(to id: UUID) {
        do { try MessageIngestionProcessor(context: context).convertToTransfer(row, destination: id) } catch { failure = error.localizedDescription }
    }
}
