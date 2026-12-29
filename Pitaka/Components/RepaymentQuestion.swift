import SwiftData
import SwiftUI

extension View {
    /// Under money that arrived from someone who owes you: one tap applies it to their oldest IOU.
    func asksIfRepayment(_ row: Transaction) -> some View { modifier(RepaymentQuestion(row: row)) }
}

private struct RepaymentQuestion: ViewModifier {
    let row: Transaction
    @AppStorage(OwnAccounts.repaymentKey) private var questions = ""
    @Query private var people: [DebtPerson]
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @State private var failure: String?
    @State private var appliedCount = 0

    func body(content: Content) -> some View {
        Group {
            if row.type == .income, row.debtEntryID == nil, !questions.isEmpty, let id = OwnAccounts.person(of: row.id, in: questions),
               let person = people.first(where: { $0.id == id }), person.remaining(.owedToMe) > 0 {
                VStack(alignment: .leading, spacing: Space.xs) {
                    content
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(failure ?? question(person)).font(.footnote).monospacedDigit().foregroundStyle(failure == nil ? AppTheme.muted : AppTheme.caution)
                        HStack(spacing: Space.s) {
                            Button { apply(to: person) } label: { Text("Apply").frame(minHeight: 30) }.accessibilityLabel("Apply to what \(person.displayName) owes")
                            Button { answered() } label: { Text("No").frame(minHeight: 30) }
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                    }
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 40 + Space.m)
                }
            } else {
                content
            }
        }
        .sensoryFeedback(.success, trigger: appliedCount)
    }

    private func question(_ person: DebtPerson) -> String {
        guard !isHidden else { return "Apply this to what \(person.displayName) owes you?" }
        let owed = person.remaining(.owedToMe), applied = min(owed, row.amount)
        let rest = row.amount > owed ? " The other \(Format.money(row.amount - owed)) stays income." : ""
        return "Apply \(Format.money(applied)) from \(row.note) to \(person.displayName)’s \(Format.money(owed)) balance?\(rest)"
    }

    private func apply(to person: DebtPerson) {
        do {
            try DebtLedgerService(context: context).apply(row, to: person)
            appliedCount += 1
            answered()
        } catch { failure = error.localizedDescription }
    }

    private func answered() { OwnAccounts().askRepayment(about: row.id, person: nil) }
}
