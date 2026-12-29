import SwiftData
import SwiftUI

/// Adds or edits a bill.
struct BillEditorSheet: View {
    @State private var model: BillEditorModel
    @State private var confirmsDelete = false
    @State private var savedCount = 0
    @FocusState private var isTyping: Bool
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.sortOrder) private var accounts: [Account]

    init(bill: RecurringBill? = nil) { _model = State(initialValue: BillEditorModel(bill)) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let message = model.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                    }
                    Section {
                        TextField("Name", text: $model.draft.name).focused($isTyping)
                        Picker("Category", selection: $model.draft.category) { ForEach(BillCategory.allCases) { Text($0.title).tag($0) } }
                        LabeledContent("Amount") {
                            TextField("0", text: $model.amountText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                                .focused($isTyping).accessibilityLabel("Amount, \(model.draft.currencyCode)")
                        }
                        if model.currencies.count > 1 {
                            Picker("Billed in", selection: $model.draft.currencyCode) { ForEach(model.currencies, id: \.self) { Text($0) } }
                        }
                    } footer: {
                        if model.amountIsUnreadable { Text("Use numbers only, like 1250.50").foregroundStyle(AppTheme.caution) }
                        else if model.draft.currencyCode != AppDefaults.baseCurrencyCode { Text("Converted at the exchange rate on the day you log it.").foregroundStyle(AppTheme.muted) }
                    }
                    LogoPicker(model: model)
                    schedule
                    payment
                    Section { TextField("Notes (optional)", text: $model.draft.notes, axis: .vertical).focused($isTyping) }
                    if model.bill != nil { existing }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(model.bill == nil ? "New bill" : "Edit bill")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!model.canSave) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.success, trigger: savedCount)
    }

    private var schedule: some View {
        Section {
            Picker("Repeats", selection: $model.cycle) { ForEach(BillingCycle.allCases) { Text($0.title).tag($0) } }
            if model.cycle == .monthly {
                Picker("Due on day", selection: $model.draft.dueDay) { ForEach(1...31, id: \.self) { Text($0, format: .number).tag($0) } }
            } else {
                DatePicker("First due", selection: $model.firstDue, in: model.firstDueRange, displayedComponents: .date)
            }
        } footer: {
            if model.cycle == .monthly, model.draft.dueDay > 28 { Text("In shorter months it’s due on the last day.").foregroundStyle(AppTheme.muted) }
        }
    }

    private var payment: some View {
        Section {
            Picker("Paid from", selection: $model.draft.fundingAccount) {
                Text("Not set").tag(Account?.none)
                ForEach(accounts.postable) { Text($0.name).tag(Optional($0)) }
            }
            Toggle("Log automatically", isOn: $model.draft.autoLogExpense)
        } footer: {
            if model.draft.autoLogExpense, model.draft.fundingAccount == nil {
                Text("Choose the account that pays, or CashSnap can’t log this by itself.").foregroundStyle(AppTheme.caution)
            } else {
                Text(model.draft.autoLogExpense ? "Logged when you open CashSnap on or after the due date. Anything already due is logged when you save."
                     : "You’ll get a Log now button on the due date. CashSnap only keeps the record. It never pays the bill.").foregroundStyle(AppTheme.muted)
            }
        }
    }

    private var existing: some View {
        Section {
            Toggle("Active", isOn: $model.draft.isActive)
            Button("Delete bill", role: .destructive) { confirmsDelete = true }
                .confirmationDialog("Delete \(model.bill?.name ?? "this bill")?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive, action: delete)
                } message: { Text("Payments you already logged stay in your history.") }
        } footer: { Text("A paused bill isn’t counted or asked for. Time spent paused is never owed.").foregroundStyle(AppTheme.muted) }
    }

    private func save() {
        let ledger = LedgerService(context: context)
        guard model.save(with: ledger) else { return }
        ledger.logAutomaticBills(rate: market.liveRate)
        savedCount += 1
        dismiss()
    }

    private func delete() {
        guard let bill = model.bill else { return }
        do { try LedgerService(context: context).delete(bill); dismiss() } catch { model.errorMessage = error.localizedDescription }
    }
}

#Preview("Light and dark", traits: .fixedLayout(width: 780, height: 900)) {
    PreviewContainer {
        HStack(spacing: 0) { ForEach([ColorScheme.light, .dark], id: \.self) { BillEditorSheet().environment(\.colorScheme, $0) } }
    }
}
#Preview("Largest text") { PreviewContainer { BillEditorSheet() }.dynamicTypeSize(.accessibility5) }
