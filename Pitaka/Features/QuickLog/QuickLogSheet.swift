import SwiftData
import SwiftUI

/// Type an amount, tap a category, tap Save. The account is remembered from last time.
struct QuickLogSheet: View {
    @State private var model: QuickLogModel
    @State private var brainDump = BrainDumpModel()
    @State private var isBrainDump = false
    @State private var confirmsDiscard = false
    @State private var isSplitting = false
    @State private var isPausing = false
    @State private var isStretching = false
    @State private var savedCount = 0
    @State private var newAccount: AccountEdit?
    @FocusState private var isWritingNote: Bool
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    @Query private var transactions: [Transaction]
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(CategoryLimits.storageKey) private var limits = CategoryLimits()

    init(mode: QuickLogModel.Mode = .expense, account: Account? = nil) {
        _model = State(initialValue: QuickLogModel(mode: mode, account: account))
    }

    /// Starts filled in, as when a paused purchase is bought after all.
    init(_ model: QuickLogModel) { _model = State(initialValue: model) }

    var body: some View {
        NavigationStack {
            Group {
                if accounts.postable.isEmpty { noAccounts } else if isBrainDump { BrainDumpView(model: brainDump) { dismiss() } } else { singleEntry }
            }
            .background(AppTheme.canvas)
            .navigationTitle(isBrainDump ? "Brain dump" : "Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasInput { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard what you typed?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isBrainDump ? "One entry" : "Brain dump") { isBrainDump.toggle() }.disabled(brainDump.stage == .reading || accounts.postable.isEmpty)
                }
            }
        }
        .presentationDetents([.large])
        .sheetSize(width: 520, height: 700)
        .interactiveDismissDisabled(hasInput)
        .sensoryFeedback(.success, trigger: savedCount)
        .sensoryFeedback(.selection, trigger: model.categoryID)
        .sensoryFeedback(.selection, trigger: model.fee)
        .sensoryFeedback(.selection, trigger: isBrainDump)
        .onAppear(perform: prepare)
        .sheet(item: $newAccount) { _ in AddEditAccountSheet() }
        // After a partial save, so the same alert is noticed if it's pasted again.
        .onChange(of: accounts.postable.map(\.id)) { old, _ in if old.isEmpty { prepare() } }
        .onChange(of: transactions.count) { brainDump.prepare(accounts: accounts, history: transactions) }
        .sheet(isPresented: $isSplitting) { SplitSheet(model: model) }
        .sheet(isPresented: $isPausing) {
            AddCoolOffSheet(title: model.note.trimmed, price: model.amount, categoryID: model.categoryID) { dismiss() }
        }
        .sheet(isPresented: $isStretching, onDismiss: { dismiss() }) { StretchIncomeSheet() }
        .task { await brainDump.warmUp() }
    }

    private func prepare() {
        model.prepare(accounts: accounts, history: transactions, assets: assets, fx: market.fx)
        brainDump.prepare(accounts: accounts, history: transactions)
    }

    /// Every entry belongs to an account, so without one there is nothing to fill in.
    private var noAccounts: some View {
        ContentUnavailableView {
            Label("No accounts", systemImage: "creditcard")
        } description: { Text("Add the account your money is in, then log here.") } actions: {
            Button("Add account", systemImage: "plus") { newAccount = AccountEdit() }.buttonStyle(.borderedProminent).tint(AppTheme.action).foregroundStyle(AppTheme.onAction)
        }
    }

    private var hasInput: Bool { model.hasInput || !brainDump.text.trimmed.isEmpty }

    private var singleEntry: some View {
        VStack(spacing: Space.s) {
            modePicker
            ScrollView {
                VStack(spacing: Space.l) {
                    // The receipts it knows are in pesos.
                    if AppDefaults.baseCurrencyCode == "PHP" {
                        ReceiptBar(model: model) { messages in
                            brainDump.open(messages)
                            isBrainDump = true
                        }
                    }
                    amount
                    switch model.mode {
                    case .expense, .income: categories; limitLine
                    case .transfer: feeChips
                    case .crypto: cryptoFields
                    }
                    details
                    if model.mode == .expense, model.takesFee { feeChips }
                    if model.mode == .crypto { feeChips }
                }
                .padding(.horizontal, Space.l).padding(.bottom, Space.l)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        #if os(macOS)
        .typesAmount(isActive: !isWritingNote, separator: model.separator, press: model.press)
        // Several lines, or a bank's email, belong in the brain dump.
        .onPasteCommand(of: [.plainText]) { providers in
            _ = providers.first?.loadTransferable(type: String.self) { result in
                guard let text = try? result.get(), !text.trimmed.isEmpty else { return }
                Task { @MainActor in
                    brainDump.text = text
                    isBrainDump = true
                }
            }
        }
        #endif
    }

    // MARK: Amount

    private var modePicker: some View {
        Picker("Type", selection: Binding(get: { model.mode }, set: { model.select($0) })) {
            ForEach(QuickLogModel.Mode.available) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().padding(.horizontal, Space.l)
    }

    private var amount: some View {
        VStack(spacing: Space.xs) {
            Button { isWritingNote = false; model.focus(.amount) } label: {
                Text("\(Format.symbol)\(model.display(.amount))")
                    .font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .foregroundStyle(model.amount > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(AppTheme.muted))
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Amount, \(Format.money(model.amount))")
            .accessibilityAddTraits(model.field == .amount ? .isSelected : [])
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(AppTheme.caution)
            } else if model.overdraws, let account = model.account {
                Text("More than \(account.name) holds in CashSnap.").font(.footnote).foregroundStyle(AppTheme.caution)
            }
        }
    }

    // MARK: Choices

    private var categories: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 260 : 76), spacing: Space.s)], spacing: Space.s) {
            ForEach(model.categories) { category in
                let isSelected = model.categoryID == category.id
                Button { model.select(categoryID: category.id) } label: {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: Space.m)) : AnyLayout(VStackLayout(spacing: Space.xs))
                    layout {
                        Image(systemName: category.symbolName).font(.title3).frame(height: Space.xl)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
                        Text(category.name).font(.footnote).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64).padding(.horizontal, Space.xs)
                    .choiceSurface(isSelected)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    /// What is left of the chosen category's limit, counting the amount being typed.
    @ViewBuilder private var limitLine: some View {
        if model.mode == .expense, let budget = limits.budgets(transactions, month: model.date).first(where: { $0.id == model.categoryID }) {
            let left = budget.left - model.ownShare
            HStack(spacing: Space.xs) {
                Text("\(budget.category.name) limit, \(model.date.formatted(.dateTime.month(.wide))):")
                Text(left < 0 ? "\(Format.moneyShort(-left)) over" : "\(Format.moneyShort(left)) left").monospacedDigit()
                    .foregroundStyle(left < 0 && !isHidden ? AppTheme.caution : AppTheme.ink).privacyMasked()
            }
            .font(.footnote).foregroundStyle(AppTheme.muted).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var feeChips: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Fee").font(.subheadline).foregroundStyle(AppTheme.muted)
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    ForEach(AppDefaults.transferFeePresets, id: \.self) { preset in
                        ChoiceChip(title: Format.moneyWhole(preset), isSelected: model.fee == .preset(preset)) { model.select(fee: .preset(preset)) }
                    }
                    ChoiceChip(title: model.fee == .custom ? "\(Format.symbol)\(model.display(.fee))" : "Custom", isSelected: model.fee == .custom) {
                        isWritingNote = false
                        model.select(fee: .custom)
                    }
                    .accessibilityLabel(model.fee == .custom ? "Custom fee, \(Format.money(model.value(.fee)))" : "Custom fee")
                }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
            if model.field == .fee { Text("Type the fee, then tap the amount to go back to it.").font(.footnote).foregroundStyle(AppTheme.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cryptoFields: some View {
        card {
            Picker("Type of trade", selection: $model.isSelling) { Text("Buy").tag(false); Text("Sell").tag(true) }
                .pickerStyle(.segmented).labelsHidden().padding(.vertical, Space.s)
            Divider()
            menuRow("Coin") {
                Picker("Coin", selection: $model.asset) { ForEach(assets) { Text("\($0.name) (\($0.symbol))").tag(Optional($0)) } }
            }
            Divider()
            typedRow(model.isSelling ? "Coins sold" : "Coins bought", unit: model.asset?.symbol ?? "", field: .quantity)
            Divider()
            typedRow("\(AppDefaults.baseCurrencyCode) per dollar", field: .rate)
            Divider()
            sourceRow
        }
    }

    private var details: some View {
        card {
            if model.mode != .crypto { sourceRow; Divider() }
            if model.mode == .transfer {
                menuRow("To") {
                    Picker("To", selection: $model.destination) {
                        Text("Choose").tag(Account?.none)
                        options(accounts.postable.filter { $0.id != model.account?.id })
                    }
                }
                Divider()
            }
            if model.mode == .expense {
                Button { isWritingNote = false; isSplitting = true } label: {
                    ValueRow("Split with others") {
                        Text(model.shares.isEmpty ? "No" : "Your share \(Format.moneyShort(model.ownShare))").foregroundStyle(model.ownShare < 0 ? AppTheme.caution : AppTheme.muted)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(model.amount <= 0)
                .accessibilityHint("For a bill you paid that others will pay you back for")
                Divider()
            }
            menuRow("Date") { DatePicker("Date", selection: $model.date, in: ...Date.now, displayedComponents: .date) }
            Divider()
            TextField("Note (optional)", text: $model.note).submitLabel(.done).focused($isWritingNote).frame(minHeight: 44)
            if model.receipt != nil {
                Divider()
                menuRow("Reference") {
                    TextField("None", text: $model.referenceNumber).submitLabel(.done).focused($isWritingNote)
                        .autocorrectionDisabled().textInputAutocapitalization(.characters).monospacedDigit()
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        .accessibilityLabel("Reference number")
                }
            }
        }
    }

    private var sourceRow: some View {
        menuRow(sourceLabel) {
            Picker(sourceLabel, selection: Binding(get: { model.account }, set: { model.select(account: $0) })) {
                if model.mode == .crypto { Text("Not linked").tag(Account?.none) } else if model.account == nil { Text("Choose").tag(Account?.none) }
                options(accounts.postable)
            }
        }
    }

    private var sourceLabel: String {
        switch model.mode {
        case .expense: "Paid from"
        case .income: "Goes to"
        case .transfer: "From"
        case .crypto: model.isSelling ? "Paid into" : "Paid from"
        }
    }

    private func options(_ accounts: [Account]) -> some View {
        ForEach(accounts) { Text($0.name).tag(Optional($0)) }
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, Space.l).padding(.vertical, Space.xs)
            .themedCard()
    }

    private func menuRow(_ label: String, @ViewBuilder picker: () -> some View) -> some View {
        let isStacked = typeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        return layout {
            Text(label).accessibilityHidden(true)
            if !isStacked { Spacer(minLength: Space.s) }
            // Menus clip their label instead of growing at the very largest sizes.
            picker().labelsHidden().pickerStyle(.menu).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func typedRow(_ label: String, unit: String = "", field: QuickLogModel.Field) -> some View {
        Button { isWritingNote = false; model.focus(field) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: Space.s)
                Text(model.display(field)).fontWeight(model.field == field ? .semibold : .regular)
                    .foregroundStyle(model.field == field ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                if !unit.isEmpty { Text(unit).foregroundStyle(AppTheme.muted) }
            }
            .monospacedDigit().frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(model.field == field ? .isSelected : [])
    }

    // MARK: Pad and Save

    private var controls: some View {
        VStack(spacing: Space.m) {
            // The keyboard takes the pad's place while a note is being written.
            if !isWritingNote, !Platform.isMac { NumberPad(separator: model.separator, press: model.press, clear: model.clear) }
            // Side by side, so the pad stays put when the first digit brings the second button in.
            HStack(spacing: Space.s) {
                if model.canPause, !isWritingNote {
                    Button { isPausing = true } label: {
                        Text("Pause 48h instead").font(.subheadline).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                            .padding(.horizontal, Space.l).frame(minHeight: 50).background(AppTheme.fill, in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(PressedStyle())
                    .accessibilityHint("Sets this aside without logging it, and asks you again later")
                }
                Button(action: save) {
                    // Says what is missing, so it has to stay readable while it can't be pressed.
                    Text(model.missing ?? "Save \(model.mode.rawValue.lowercased())").fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(model.missing == nil ? AppTheme.onAction : AppTheme.muted)
                        .padding(.horizontal, Space.s).frame(maxWidth: .infinity, minHeight: 50)
                        .background(model.missing == nil ? AppTheme.action : AppTheme.fill, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(PressedStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(model.missing != nil)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(.smooth(duration: 0.2), value: model.canPause)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        .background(AppTheme.canvas)
    }

    private func save() {
        guard model.save(with: LedgerService(context: context)) else { return }
        savedCount += 1
        // A screenshot of money received can be a repayment too. Its reference is what lets that be undone.
        if let row = model.saved, model.receipt != nil, !row.referenceNumber.isEmpty { MessageIngestionProcessor(context: context).askAboutRepayment(row) }
        AccessibilityNotification.Announcement("Saved").post()
        if model.asksHowLong(payday) { isStretching = true } else { dismiss() }
    }
}

/// Dims while pressed only. The label already shows when it is disabled.
struct PressedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

extension View {
    /// The + button, in the same place on every tab. Lists get room to scroll clear of it.
    func quickLogButton(_ action: @escaping () -> Void) -> some View { modifier(QuickLogButton(action: action)) }
}

/// Steps aside while you scroll down, so it doesn't cover amounts, and returns when you scroll up.
private struct QuickLogButton: ViewModifier {
    let action: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var steppedAside = false

    private var isHidden: Bool { steppedAside && !isVoiceOverOn && !isSwitchControlOn }

    func body(content: Content) -> some View {
        #if os(macOS)
        // The toolbar has the button, and ⌘N.
        content
        #else
        floating(content)
        #endif
    }

    private func floating(_ content: Content) -> some View {
        content.contentMargins(.bottom, 72, for: .scrollContent)
            .onScrollGeometryChange(for: ScrollPlace.self) { ScrollPlace($0) } action: { old, new in
                if new.isAtTop || new.isAtEnd || new.offset < old.offset { steppedAside = false } else if new.offset > old.offset { steppedAside = true }
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: action) {
                    Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(AppTheme.onAction)
                        .frame(width: 56, height: 56).background(AppTheme.action, in: .circle)
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .padding(.trailing, Space.l).padding(.bottom, Space.m)
                .accessibilityLabel("Log a transaction")
                .opacity(isHidden ? 0 : 1).scaleEffect(isHidden && !reduceMotion ? 0.8 : 1)
                .allowsHitTesting(!isHidden)
                .animation(.easeOut(duration: 0.2), value: isHidden)
            }
    }
}

/// Rounded to steps, so a trembling finger doesn't count as a change of direction.
private struct ScrollPlace: Equatable {
    let offset: Int
    let isAtTop: Bool
    let isAtEnd: Bool

    init(_ geometry: ScrollGeometry) {
        let y = geometry.contentOffset.y + geometry.contentInsets.top
        let end = geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height
        offset = Int(y / 12)
        isAtTop = y <= 12
        isAtEnd = y >= end - 12
    }
}

#Preview("Expense") { PreviewContainer { QuickLogSheet() } }
#Preview("Transfer, dark") { PreviewContainer { QuickLogSheet(mode: .transfer) }.preferredColorScheme(.dark) }
#Preview("Crypto") { PreviewContainer { QuickLogSheet(mode: .crypto) } }
#Preview("Largest text") { PreviewContainer { QuickLogSheet() }.dynamicTypeSize(.accessibility5) }
