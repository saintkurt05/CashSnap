import SwiftData
import SwiftUI

/// Records all or part of what is left on one IOU.
struct RecordRepaymentSheet: View {
    let entry: DebtEntry
    @State private var amountText = ""
    @State private var account: Account?
    @State private var date = Date.now
    @State private var note = ""
    @State private var failure: String?
    @State private var savedCount = 0
    @State private var isReady = false
    @FocusState private var isTyping: Bool
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var transactions: [Transaction]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private var amount: Decimal? { Format.parse(amountText).flatMap { $0 > 0 ? $0 : nil } }
    private var isOwedToMe: Bool { entry.direction == .owedToMe }
    private var after: Decimal { entry.remainingAmount - (amount ?? 0) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    Section {
                        NumberField(label: "Amount", unit: AppDefaults.baseCurrencyCode, text: $amountText, isTyping: $isTyping)
                        ValueRow("Left after this") {
                            if after < 0 { Text("Too much").foregroundStyle(AppTheme.caution) }
                            else if after == 0 { Label("Settled", systemImage: "checkmark.circle").labelStyle(.compact).foregroundStyle(AppTheme.gain) }
                            else { Text(Format.money(after)).contentTransition(.numericText()).privacyMasked() }
                        }
                    } header: { Text([entry.person?.displayName, entry.title].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(AppTheme.muted) } footer: {
                        if after < 0 { Text("Only \(Format.money(entry.remainingAmount)) is left. Log anything extra as income.").foregroundStyle(AppTheme.caution) }
                    }
                    Section {
                        Picker(isOwedToMe ? "Received in" : "Paid from", selection: $account) {
                            Text(isOwedToMe ? "Record only, already added" : "Record only, already deducted").tag(Account?.none)
                            ForEach(accounts.postable) { Text($0.name).tag(Optional($0)) }
                        }
                        DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                        TextField("Note (optional)", text: $note).focused($isTyping)
                    } footer: {
                        Text(account == nil ? "No balance changes. Use this if the account already shows it."
                             : isOwedToMe ? "Added to this account, but not counted as income." : "Taken from this account, but not counted as spending.").foregroundStyle(AppTheme.muted)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Record payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(amount == nil || after < 0) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.success, trigger: savedCount)
        .onAppear {
            guard !isReady else { return }
            isReady = true
            amountText = Format.editable(entry.remainingAmount)
            account = accounts.postable.first { $0.id == entry.fundingAccountID }
                ?? AccountSuggestion.account(for: isOwedToMe ? .loanRepayment : .debtPaid, categoryID: nil, history: transactions.sorted { $0.date > $1.date }, accounts: accounts)
        }
    }

    private func save() {
        guard let amount else { return }
        do {
            try DebtLedgerService(context: context).repay(entry, amount: amount, account: account, date: date, note: note)
            savedCount += 1
            AccessibilityNotification.Announcement("Saved").post()
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 700)) { ModesPreview { PreviewContainer { FirstDebtPreview() } } }

private struct FirstDebtPreview: View {
    @Query private var people: [DebtPerson]
    var body: some View { if let entry = DebtSummary(people).people.last?.entries.first { RecordRepaymentSheet(entry: entry) } }
}
