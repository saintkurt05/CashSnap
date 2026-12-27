import SwiftData
import SwiftUI

/// Logs a buy, sell or conversion of one coin.
struct CoinTradeSheet: View {
    @State private var model: CoinTradeModel
    @State private var confirmsDiscard = false
    @State private var savedCount = 0
    @FocusState private var isTyping: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Account> { !$0.isArchived }, sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]

    init(mode: CoinTradeModel.Mode, asset: AssetHolding, fx: FXQuote?) {
        _model = State(initialValue: CoinTradeModel(mode: mode, asset: asset, fx: fx))
    }

    private var modes: [CoinTradeModel.Mode] { model.asset.isWatchlistOnly ? [.buy] : CoinTradeModel.Mode.allCases }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let message = model.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                    }
                    if modes.count > 1 {
                        Picker("Type", selection: $model.mode) { ForEach(modes) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden().listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    if model.mode == .convert { conversionFields } else { tradeFields }
                    Section {
                        DatePicker("Date", selection: $model.date, in: ...Date.now)
                        TextField("Note (optional)", text: $model.note, axis: .vertical).focused($isTyping)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("\(model.mode.rawValue) \(model.asset.symbol)")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(model.hasInput)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if model.hasInput { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard this entry?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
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
            .sensoryFeedback(.success, trigger: savedCount)
        }
    }

    @ViewBuilder private var tradeFields: some View {
        let isBuy = model.mode == .buy
        Section {
            field(isBuy ? "You paid" : "You received", unit: AppDefaults.baseCurrencyCode, text: $model.amountText)
            field(isBuy ? "Coins bought" : "Coins sold", unit: model.asset.symbol, text: $model.quantityText)
            if !isBuy { owned }
            Picker(isBuy ? "Paid from" : "Paid into", selection: $model.account) {
                Text("Not linked").tag(Account?.none)
                ForEach(accounts.postable) { Text($0.name).tag(Optional($0)) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if let price = model.unitPriceUSD { Text("\(Format.usd(price)) per \(model.asset.symbol)") }
                if let account = model.account, let balance = model.projectedBalance {
                    HStack(spacing: Space.xs) {
                        Text("\(account.name) will show")
                        Text(Format.money(balance)).foregroundStyle(balance < 0 ? AppTheme.caution : AppTheme.muted).privacyMasked()
                    }
                } else if model.account == nil {
                    Text(isBuy ? "Not linked means no account pays for it. Use this for coins you already had." : "Not linked means the money isn’t added to an account.")
                }
            }
            .monospacedDigit().foregroundStyle(AppTheme.muted)
        }
        Section {
            field("\(AppDefaults.baseCurrencyCode) per dollar", text: $model.rateText)
            field("Fee", prompt: "None", text: $model.feeText)
            Picker("Fee charged in", selection: $model.feeCurrency) {
                if AppDefaults.baseCurrencyCode != "USD" { Text(AppDefaults.baseCurrencyCode).tag(FeeCurrency.base) }
                Text("USD").tag(AppDefaults.baseCurrencyCode == "USD" ? FeeCurrency.base : .usd)
                Text(model.feeSymbol).tag(FeeCurrency.token)
            }
        } header: { Text("Rate and fee").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if let gap = model.rateGap { Text("\(Format.symbol)\(Format.rate(abs(gap))) \(gap > 0 ? "above" : "below") the market rate per dollar.") }
                Text(model.feeCurrency == .token ? "The fee is taken from your \(model.feeSymbol), not your account."
                     : isBuy ? "The fee is added to what you paid." : "The fee is taken from what you received.")
                Text("For P2P, use the rate the seller or buyer gave you.")
            }
            .foregroundStyle(AppTheme.muted)
        }
    }

    @ViewBuilder private var conversionFields: some View {
        Section {
            field("You gave", unit: model.asset.symbol, text: $model.quantityText)
            owned
            Picker("To", selection: $model.toAsset) {
                Text("Choose").tag(AssetHolding?.none)
                ForEach(assets.filter { $0.id != model.asset.id }) { Text("\($0.name) (\($0.symbol))").tag(Optional($0)) }
            }
            field("You got", unit: model.toAsset?.symbol ?? "", text: $model.toQuantityText)
        } footer: { Text("Enter what you got before any coin fee. To convert into another coin, add it to your watchlist first.").foregroundStyle(AppTheme.muted) }
        Section {
            field("Value", unit: "USD", prompt: model.suggestedValueUSD.map { Format.usd($0) } ?? "0", text: $model.valueUSDText)
            field("\(AppDefaults.baseCurrencyCode) per dollar", text: $model.rateText)
            field("Fee", unit: model.feeSymbol, prompt: "None", text: $model.feeText)
        } header: { Text("Rate and fee").foregroundStyle(AppTheme.muted) } footer: {
            Text(model.suggestedValueUSD == nil ? "Enter what the coins were worth in dollars." : "Leave the value blank to use the current price.")
                .foregroundStyle(AppTheme.muted)
        }
    }

    private var owned: some View {
        ValueRow("You own") { Text("\(Format.quantity(model.asset.quantity)) \(model.asset.symbol)").foregroundStyle(AppTheme.muted).privacyMasked() }
    }

    private func field(_ label: String, unit: String = "", prompt: String = "0", text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(label).accessibilityHidden(true)
                TextField(prompt, text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                    .focused($isTyping).accessibilityLabel(unit.isEmpty ? label : "\(label), \(unit)")
                if !unit.isEmpty { Text(unit).foregroundStyle(AppTheme.muted).accessibilityHidden(true) }
            }
            if !text.wrappedValue.trimmed.isEmpty, Format.parse(text.wrappedValue) == nil {
                Text("Use numbers only, like 1250.50").font(.footnote).foregroundStyle(AppTheme.caution)
            }
        }
    }
}
