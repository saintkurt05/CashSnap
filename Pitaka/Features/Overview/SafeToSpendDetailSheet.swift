import SwiftData
import SwiftUI

/// Shows the sums behind the daily pace, sets payday, and tries out a purchase.
struct SafeToSpendDetailSheet: View {
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var storedBuffer = ""
    @State private var bufferText = ""
    @State private var purchaseText = ""
    @State private var showsAccounts = false
    @State private var failure: String?
    @State private var showsBills = true
    @FocusState private var isTypingBuffer: Bool
    @FocusState private var isTypingPurchase: Bool
    @Environment(MarketStore.self) private var market
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]

    var body: some View {
        let safe = SafeToSpendCalculator(payday: payday, buffer: DecimalStorage.decode(storedBuffer)).snapshot(accounts: accounts, bills: bills, rate: market.usdRate)
        NavigationStack {
            ScrollViewReader { scroll in
                GroupedList {
                    Group {
                        sums(safe)
                        paydaySection(safe)
                        bufferSection
                        purchase(safe)
                    }
                    .themedRows()
                }
                // The keyboard and its Done button would otherwise cover the field and the result under it.
                .task(id: [isTypingBuffer, isTypingPurchase]) {
                    guard isTypingBuffer || isTypingPurchase, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
                    withAnimation { scroll.scrollTo(isTypingBuffer ? "buffer" : "purchase", anchor: .center) }
                }
                .onChange(of: purchaseText) { withAnimation { scroll.scrollTo("purchase", anchor: .center) } }
            }
            .themedScreen()
            .navigationTitle("Safe to spend")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                // Number pads have no return key.
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTypingBuffer = false; isTypingPurchase = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.selection, trigger: payday)
        .onAppear { if let buffer = DecimalStorage.decode(Optional(storedBuffer)), buffer > 0 { bufferText = Format.editable(buffer) } }
        .onChange(of: bufferText) {
            // Half-typed text keeps the last good value.
            if bufferText.trimmed.isEmpty { storedBuffer = "" } else if let value = Format.parse(bufferText), value >= 0 { storedBuffer = DecimalStorage.encode(value) }
        }
    }

    private func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

    // MARK: Sums

    private func sums(_ safe: SafeToSpendSnapshot) -> some View {
        let leftOut = safe.parked.map(\.name) + (AppDefaults.cryptoEnabled ? ["coins"] : [])
        return Section {
            DisclosureGroup(isExpanded: $showsAccounts) {
                ForEach(accounts.postable) { account in accountButton(account) }
                if let failure { Text(failure).font(.footnote).foregroundStyle(AppTheme.caution) }
            } label: { ValueRow("Spendable accounts") { Text(Format.money(safe.spendablePool)).privacyMasked() } }

            if safe.unpaid.isEmpty, safe.paid.isEmpty {
                ValueRow("Bills before \(day(safe.nextPayday))") { Text("None").foregroundStyle(AppTheme.muted) }
            } else {
                DisclosureGroup(isExpanded: $showsBills) {
                    ForEach(safe.unpaid) { DueBillRow(bill: $0) }
                    ForEach(safe.paid) { PaidBillRow(bill: $0) }
                } label: { ValueRow("Bills before \(day(safe.nextPayday))") { Text(Format.moneySigned(-safe.unpaidBills)).privacyMasked() } }
            }
            if safe.buffer > 0 { ValueRow("Safety buffer") { Text(Format.moneySigned(-safe.buffer)).privacyMasked() } }
            ValueRow("Safe to spend") { Text(Format.money(safe.safePool)).foregroundStyle(safe.safePool < 0 && !isHidden ? AppTheme.caution : AppTheme.ink).privacyMasked() }.fontWeight(.semibold)
            ValueRow("Split over \(safe.daysUntilPayday == 1 ? "1 day" : "\(safe.daysUntilPayday) days")") { Text("\(Format.money(safe.exactPace)) / day").privacyMasked() }.fontWeight(.semibold)
        } header: {
            SafeToSpendPaceLine(snapshot: safe).textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if safe.status == .tight, !isHidden { Text("It’s a little tight until payday.").foregroundStyle(AppTheme.muted) }
                if !leftOut.isEmpty { Text("Not counted: \(leftOut.formatted(.list(type: .and))). Open Spendable accounts to choose what counts.").foregroundStyle(AppTheme.muted) }
                if !safe.uncounted.isEmpty { Text("Bills shown in dollars aren’t in the total: no exchange rate yet.").foregroundStyle(AppTheme.caution) }
                else if safe.unpaid.contains(where: { $0.currencyCode != AppDefaults.baseCurrencyCode }) { MarketStatus() }
            }
        }
    }

    /// Tapping counts the account or leaves it out, like the buckets on Overview.
    private func accountButton(_ account: Account) -> some View {
        Button {
            do { try LedgerService(context: context).setSpendable(!account.isSpendable, account); failure = nil } catch { failure = error.localizedDescription }
        } label: {
            HStack(spacing: Space.s) {
                ValueRow(account.name) { Text(Format.money(account.balance)).privacyMasked() }.foregroundStyle(account.isSpendable ? AppTheme.ink : AppTheme.muted)
                Image(systemName: account.isSpendable ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(account.isSpendable ? AnyShapeStyle(.tint) : AnyShapeStyle(AppTheme.muted))
                    .contentTransition(.symbolEffect(.replace))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .sensoryFeedback(.selection, trigger: account.isSpendable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(account.isSpendable ? .isSelected : [])
        .accessibilityHint(account.isSpendable ? "Leaves this account out of safe to spend" : "Counts this account in safe to spend")
    }

    // MARK: Purchase

    private func purchase(_ safe: SafeToSpendSnapshot) -> some View {
        Section {
            NumberField(label: "What if I spend", unit: AppDefaults.baseCurrencyCode, text: $purchaseText, isTyping: $isTypingPurchase).id("purchase")
            if let amount = Format.parse(purchaseText), amount > 0 {
                let after = safe.simulatePurchase(amount)
                if isHidden {
                    Text("Show balances to see the result.").foregroundStyle(AppTheme.muted)
                } else {
                    Label(Self.verdict(before: safe, after: after), systemImage: after.safePool < 0 ? "exclamationmark.triangle" : "arrow.right.circle")
                        .foregroundStyle(after.safePool < 0 ? AppTheme.caution : AppTheme.ink).monospacedDigit().contentTransition(.opacity)
                }
            }
        } header: { Text("Try a purchase").foregroundStyle(AppTheme.muted) } footer: { Text("Nothing is saved.").foregroundStyle(AppTheme.muted) }
    }

    static func verdict(before: SafeToSpendSnapshot, after: SafeToSpendSnapshot) -> String {
        func pace(_ snapshot: SafeToSpendSnapshot) -> String { "\(Format.moneyWhole(snapshot.dailyPace)) / day" }
        if after.safePool >= 0 {
            return before.dailyPace == after.dailyPace ? "Your pace stays at \(pace(before))." : "Drops your pace from \(pace(before)) to \(pace(after))."
        }
        let over = before.safePool < 0 ? "You’re already \(Format.money(before.shortfall)) short before payday." : "That’s \(Format.money(after.shortfall)) more than is safe before payday."
        let savings = after.parked.filter { $0.balance > 0 }.map(\.name)
        return savings.isEmpty ? over : "\(over) It would mean dipping into \(savings.formatted(.list(type: .or)))."
    }

    // MARK: Payday and buffer

    private enum Rhythm: String, CaseIterable, Identifiable {
        case kinsenas = "Kinsenas", monthly = "Monthly", biweekly = "2 weeks"
        var id: String { rawValue }
    }

    private var rhythm: Rhythm {
        switch payday {
        case .kinsenas: .kinsenas
        case .monthly: .monthly
        case .biweekly: .biweekly
        }
    }

    private func paydaySection(_ safe: SafeToSpendSnapshot) -> some View {
        Section {
            Picker("Payday", selection: Binding(get: { rhythm }, set: { choice in
                switch choice {
                case .kinsenas: payday = .kinsenas
                case .monthly: payday = .monthly(day: 30)
                case .biweekly: payday = .biweekly(anchor: safe.nextPayday)
                }
            })) { ForEach(Rhythm.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            switch payday {
            case .kinsenas: EmptyView()
            case let .monthly(day):
                Picker("Paid on day", selection: Binding(get: { day }, set: { payday = .monthly(day: $0) })) {
                    ForEach(1...31, id: \.self) { Text($0 == 31 ? "Last day" : $0.formatted()).tag($0) }
                }
            case let .biweekly(anchor):
                DatePicker("Any payday", selection: Binding(get: { anchor }, set: { payday = .biweekly(anchor: $0) }), displayedComponents: .date)
            }
        } header: { Text("Payday").foregroundStyle(AppTheme.muted) } footer: {
            Text("\(rhythmNote) Next payday: \(safe.nextPayday.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())).").foregroundStyle(AppTheme.muted)
        }
    }

    private var rhythmNote: String {
        switch payday {
        case .kinsenas: "Every 15th and 30th, or the last day of February."
        case let .monthly(day): day > 28 && day < 31 ? "In shorter months, the last day." : "Once a month."
        case .biweekly: "Every 14 days."
        }
    }

    private var bufferSection: some View {
        Section {
            // A saved amount, so it hides like a balance.
            if isHidden, !bufferText.isEmpty { ValueRow("Safety buffer") { Text(bufferText).privacyMasked() } }
            else { NumberField(label: "Safety buffer", unit: AppDefaults.baseCurrencyCode, prompt: "None", text: $bufferText, isTyping: $isTypingBuffer).id("buffer") }
        } footer: { Text("An amount to always leave untouched.").foregroundStyle(AppTheme.muted) }
    }
}

private struct PaidBillRow: View {
    let bill: SafeToSpendSnapshot.PaidBill

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            SubscriptionLogoBadge(badge: bill.badge)
            AdaptiveRow {
                Text(bill.name)
                Text(bill.dueDate.formatted(.dateTime.month(.abbreviated).day())).font(.subheadline)
            } trailing: { HStack(spacing: Space.xs) { Image(systemName: "checkmark.circle").accessibilityHidden(true); Text("Paid") }.font(.subheadline) }
                .rowSeparatorStartsHere()
        }
        .foregroundStyle(AppTheme.muted)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 1100)) { ModesPreview { PreviewContainer { SafeToSpendDetailSheet() } } }
#Preview("Short of money") {
    let settings = UserDefaults(suiteName: "PitakaPreviewShort") ?? .standard
    settings.set("500000", forKey: SafeToSpendCalculator.bufferKey)
    return PreviewContainer { SafeToSpendDetailSheet() }.defaultAppStorage(settings)
}
#Preview("Largest text") { PreviewContainer { SafeToSpendDetailSheet() }.dynamicTypeSize(.accessibility5) }
