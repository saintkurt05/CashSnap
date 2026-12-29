import SwiftData
import SwiftUI

enum AccountAction: String, CaseIterable, Identifiable {
    case expense, transfer, reconcile

    var id: String { rawValue }
    var title: String {
        switch self {
        case .expense: "Add expense"
        case .transfer: "Transfer"
        case .reconcile: "Reconcile balance"
        }
    }
    var symbolName: String {
        switch self {
        case .expense: "minus.circle"
        case .transfer: "arrow.left.arrow.right"
        case .reconcile: "checkmark.circle"
        }
    }
}

struct AccountActionRequest: Identifiable {
    let id = UUID()
    let action: AccountAction
    let account: Account
}

/// What a card menu item opens.
struct AccountActionSheet: View {
    let request: AccountActionRequest

    private var pocket: Account? { request.account.isContainer ? request.account.sortedPockets.first : request.account }

    var body: some View {
        switch request.action {
        case .expense: QuickLogSheet(mode: .expense, account: pocket)
        case .transfer: QuickLogSheet(mode: .transfer, account: pocket)
        case .reconcile: ReconcileSheet(account: request.account)
        }
    }
}

/// Matches the ledger to what the account really holds.
struct ReconcileSheet: View {
    let account: Account
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var target: Account?
    @State private var amountText = ""
    @State private var note = ""
    @State private var errorMessage: String?
    @State private var savedCount = 0
    @State private var alreadyMatches = false
    @AppStorage(ReconcileChecks.storageKey) private var checks = ReconcileChecks()
    @FocusState private var amountIsFocused: Bool

    private var targets: [Account] { account.isContainer ? account.sortedPockets : [account] }
    private var amount: Decimal? { Format.parse(amountText) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        LabeledContent("Actual balance") {
                            TextField(Format.money(0), text: $amountText)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().focused($amountIsFocused)
                        }
                        if targets.count > 1 {
                            Picker("Pocket", selection: $target) { ForEach(targets) { Text($0.name).tag(Optional($0)) } }
                        }
                    } header: { if targets.count == 1, let target { Text(target.name).foregroundStyle(AppTheme.muted) } } footer: {
                        if alreadyMatches {
                            Label("This already matches CashSnap, so there’s nothing to change.", systemImage: "checkmark.circle").foregroundStyle(AppTheme.gain)
                        } else if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                        } else {
                            Text("Enter what the account really holds. The difference is saved as an adjustment, and your history stays as it is.").foregroundStyle(AppTheme.muted)
                        }
                    }
                    if let target {
                        Section {
                            ValueRow("CashSnap says") { Text(Format.money(target.balance)).privacyMasked() }
                            if let amount { ValueRow("Adjustment") { SignedAmount(text: Format.moneySigned(amount - target.balance), value: amount - target.balance).privacyMasked() } }
                        }
                    }
                    Section { TextField("Note (optional)", text: $note) }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Reconcile balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if alreadyMatches { Button("Done") { dismiss() } }
                    else { Button("Save", action: save).disabled(amount == nil || target == nil) }
                }
            }
        }
        .sheetSize()
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.success, trigger: savedCount)
        .onChange(of: amountText) { clearMessages() }
        .onChange(of: target) { clearMessages() }
        .onAppear {
            target = targets.first
            amountIsFocused = true
        }
    }

    private func save() {
        guard let amount, let target else { return }
        do {
            try LedgerService(context: context).reconcile(target, actualBalance: amount, note: note.trimmed)
            checks.mark(target.id)
            savedCount += 1
            dismiss()
        } catch LedgerError.noDifference {
            checks.mark(target.id)
            alreadyMatches = true
            savedCount += 1
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearMessages() {
        errorMessage = nil
        alreadyMatches = false
    }
}

#Preview { PreviewContainer { ReconcileSheet(account: Account(name: "Cash", kind: .cash)) } }
