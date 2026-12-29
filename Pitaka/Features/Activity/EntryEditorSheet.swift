import SwiftData
import SwiftUI

/// Corrects or deletes one logged entry.
struct EntryEditorSheet: View {
    let row: Transaction
    @Environment(\.modelContext) private var context
    @State private var model: EntryEditorModel?

    var body: some View {
        // Made once, so typing survives anything that redraws the list behind.
        Group { if let model { EntryForm(model: model) } else { AppTheme.canvas } }
            .onAppear { if model == nil { model = EntryEditorModel(row: row, ledger: LedgerService(context: context)) } }
    }
}

private struct EntryForm: View {
    @Bindable var model: EntryEditorModel
    @State private var confirmsDiscard = false
    @State private var confirmsDelete = false
    @State private var savedCount = 0
    @FocusState private var isTyping: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]

    private var base: String { AppDefaults.baseCurrencyCode }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let message = model.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                    }
                    if !model.types.isEmpty {
                        Picker("Type", selection: Binding(get: { model.fields.type }, set: model.select)) {
                            ForEach(model.types) { Text($0 == .cryptoBuy ? "Buy" : $0 == .cryptoSell ? "Sell" : $0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    Section { numbers } header: {
                        if model.types.isEmpty { Text(model.title).foregroundStyle(AppTheme.muted) }
                    } footer: { footer }
                    if model.kind == .trade || model.kind == .conversion { rateAndFee }
                    Section {
                        DatePicker("Date", selection: $model.fields.date, in: ...max(.now, model.fields.date))
                        TextField("Note (optional)", text: $model.fields.note, axis: .vertical).focused($isTyping)
                        TextField("Reference number (optional)", text: $model.fields.reference).focused($isTyping)
                            .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    }
                    Section {
                        Button("Delete entry", role: .destructive) { confirmsDelete = true }
                            .confirmationDialog("Delete this entry?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { if model.delete(with: LedgerService(context: context)) { dismiss() } }
                            } message: {
                                Text(model.kind == .conversion ? "Both halves of this conversion are removed. This can’t be undone." : "Balances update. This can’t be undone.")
                            }
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(model.hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if model.hasChanges { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard model.save(with: LedgerService(context: context)) else { return }
                        savedCount += 1
                        dismiss()
                    }
                    .disabled(!model.canSave)
                }
                // Number pads have no return key.
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.success, trigger: savedCount)
    }

    @ViewBuilder private var numbers: some View {
        switch model.kind {
        case .everyday:
            field("Amount", unit: base, \.amount)
            if model.takesFee { field("Fee", unit: base, prompt: "None", \.fee) }
            if !model.categories.isEmpty {
                Picker("Category", selection: $model.fields.categoryID) {
                    // Also covers an entry whose category was since removed from AppDefaults.
                    if Category.find(model.fields.categoryID) == nil { Text("Choose").tag(model.fields.categoryID) }
                    ForEach(model.categories) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            account([.income, .loanRepayment, .borrowed].contains(model.fields.type) ? "Goes to" : model.fields.type == .transfer ? "From" : "Paid from", deleted: model.deletedAccount, $model.fields.account)
            if model.fields.type == .transfer { account("To", deleted: model.deletedDestination, $model.fields.destination) }
        case .trade:
            let isBuy = model.fields.type == .cryptoBuy
            coin("Coin", $model.fields.asset)
            field(isBuy ? "You paid" : "You received", unit: base, \.amount)
            field(isBuy ? "Coins bought" : "Coins sold", unit: model.fields.asset?.symbol ?? "", \.quantity)
            account(isBuy ? "Paid from" : "Paid into", none: "Not linked", deleted: model.deletedAccount, $model.fields.account)
        case .conversion:
            coin("From", $model.fields.asset)
            field("You gave", unit: model.fields.asset?.symbol ?? "", \.quantity)
            coin("To", $model.fields.toAsset)
            field("You got", unit: model.fields.toAsset?.symbol ?? "", \.toQuantity)
            field("Value", unit: "USD", \.amount)
        case .adjustment:
            field("Actual balance", unit: base, \.amount)
        }
    }

    private var rateAndFee: some View {
        Section {
            field("\(base) per dollar", \.rate)
            field("Fee", unit: model.kind == .conversion ? model.fields.toAsset?.symbol ?? "" : "", prompt: "None", \.fee)
            if model.kind == .trade {
                Picker("Fee charged in", selection: $model.fields.feeCurrency) {
                    Text(base).tag(FeeCurrency.base)
                    if base != "USD" { Text("USD").tag(FeeCurrency.usd) }
                    Text(model.fields.asset?.symbol ?? "Coin").tag(FeeCurrency.token)
                }
            }
        } header: { Text("Rate and fee").foregroundStyle(AppTheme.muted) }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if model.kind == .adjustment { Text("What the account really held when you reconciled it.") }
            if let note = model.debtNote { Text(note) }
            ForEach(model.projectedBalances, id: \.account.id) { account, balance in
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: Space.xs))
                layout {
                    Text("\(account.name) will show")
                    Text(Format.money(balance)).foregroundStyle(balance < 0 ? AppTheme.caution : AppTheme.muted).privacyMasked()
                }
            }
        }
        .monospacedDigit().foregroundStyle(AppTheme.muted)
    }

    private func account(_ label: String, none: String = "Choose", deleted: String? = nil, _ selection: Binding<Account?>) -> some View {
        // An entry may belong to an account that was archived since.
        let postable = accounts.postable
        let choices = postable + (selection.wrappedValue.map { postable.contains($0) ? [] : [$0] } ?? [])
        return Picker(label, selection: selection) {
            if none != "Choose" || deleted != nil || selection.wrappedValue == nil { Text(deleted ?? none).tag(Account?.none) }
            ForEach(choices) { Text($0.isArchived ? "\($0.name) (archived)" : $0.name).tag(Optional($0)) }
        }
    }

    private func coin(_ label: String, _ selection: Binding<AssetHolding?>) -> some View {
        Picker(label, selection: selection) { ForEach(assets) { Text("\($0.name) (\($0.symbol))").tag(Optional($0)) } }
    }

    private func field(_ label: String, unit: String = "", prompt: String = "0", _ path: WritableKeyPath<EntryEditorModel.Fields, String>) -> some View {
        NumberField(label: label, unit: unit, prompt: prompt, text: $model.fields[dynamicMember: path], isTyping: $isTyping)
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 800)) {
    ModesPreview { PreviewContainer { FirstEntryPreview() } }
}
#Preview("Largest text") { PreviewContainer { FirstEntryPreview() }.dynamicTypeSize(.accessibility5) }

private struct FirstEntryPreview: View {
    @Query(sort: \Transaction.date, order: .reverse) private var rows: [Transaction]
    var body: some View { if let row = rows.first { EntryEditorSheet(row: row) } }
}
