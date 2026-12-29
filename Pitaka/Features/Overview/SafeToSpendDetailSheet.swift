import SwiftData
import SwiftUI

/// Shows the sums behind the daily pace, sets payday, and tries out a purchase.
struct SafeToSpendDetailSheet: View {
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var storedBuffer = ""
    @AppStorage(MoneyForecast.dailyAmountKey) private var storedDaily = ""
    @State private var bufferText = ""
    @State private var dailyText = ""
    @State private var purchaseText = ""
    @State private var showsAccounts = false
    @State private var failure: String?
    @State private var showsBills = true
    @State private var showsDebts = true
    @FocusState private var isTypingBuffer: Bool
    @FocusState private var isTypingPurchase: Bool
    @FocusState private var isTypingDaily: Bool
    @Environment(MarketStore.self) private var market
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query private var people: [DebtPerson]

    /// The field being typed in, by its scroll id.
    private var typing: String? { isTypingBuffer ? "buffer" : isTypingDaily ? "daily" : isTypingPurchase ? "purchase" : nil }

    var body: some View {
        let safe = snapshot(for: payday)
        NavigationStack {
            ScrollViewReader { scroll in
                GroupedList {
                    Group {
                        sums(safe)
                        if !safe.isPayday { checkUntil(safe) }
                        forecast(safe)
                        paydaySection(safe)
                        bufferSection
                        purchase(safe)
                    }
                    .themedRows()
                }
                // The keyboard and its Done button would otherwise cover the field and the result under it.
                .task(id: typing) {
                    guard let typing, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
                    withAnimation { scroll.scrollTo(typing, anchor: .center) }
                }
                .onChange(of: purchaseText) { withAnimation { scroll.scrollTo("purchase", anchor: .center) } }
                // Also filled in when the sheet opens, which shouldn't scroll.
                .onChange(of: dailyText) { if isTypingDaily { withAnimation { scroll.scrollTo("daily", anchor: .center) } } }
            }
            .themedScreen()
            .navigationTitle("Safe to spend")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                // Number pads have no return key.
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTypingBuffer = false; isTypingPurchase = false; isTypingDaily = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.selection, trigger: payday)
        .onAppear {
            // Months of bills would push the dates to choose from off the screen.
            if !payday.isPayday { (showsBills, showsDebts) = (false, false) }
            if let buffer = DecimalStorage.decode(Optional(storedBuffer)), buffer > 0 { bufferText = Format.editable(buffer) }
            if let daily = DecimalStorage.decode(Optional(storedDaily)), daily > 0 { dailyText = Format.editable(daily) }
        }
        .onChange(of: bufferText) { storedBuffer = Self.stored(bufferText, last: storedBuffer) }
        .onChange(of: dailyText) { storedDaily = Self.stored(dailyText, last: storedDaily) }
    }

    /// Half-typed text keeps the last good value.
    private static func stored(_ text: String, last: String) -> String {
        if text.trimmed.isEmpty { return "" }
        guard let value = Format.parse(text), value >= 0 else { return last }
        return DecimalStorage.encode(value)
    }

    private func calculator(_ schedule: PaydaySchedule) -> SafeToSpendCalculator { SafeToSpendCalculator(payday: schedule, buffer: DecimalStorage.decode(storedBuffer)) }
    private func snapshot(for schedule: PaydaySchedule) -> SafeToSpendSnapshot {
        calculator(schedule).snapshot(accounts: accounts, bills: bills, people: people, rate: market.usdRate)
    }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
    private static func span(_ safe: SafeToSpendSnapshot) -> String { safe.isPayday ? "before \(day(safe.nextPayday))" : "up to \(day(safe.lastDay))" }

    // MARK: Sums

    private func sums(_ safe: SafeToSpendSnapshot) -> some View {
        let leftOut = safe.parked.map(\.name) + (AppDefaults.cryptoEnabled ? ["coins"] : [])
        return Section {
            DisclosureGroup(isExpanded: $showsAccounts) {
                ForEach(accounts.postable) { account in accountButton(account) }
                if let failure { Text(failure).font(.footnote).foregroundStyle(AppTheme.caution) }
            } label: { ValueRow("Spendable accounts") { Text(Format.money(safe.spendablePool)).privacyMasked() } }

            if safe.unpaid.isEmpty, safe.paid.isEmpty {
                ValueRow("Bills \(Self.span(safe))") { Text("None").foregroundStyle(AppTheme.muted) }
            } else {
                DisclosureGroup(isExpanded: $showsBills) {
                    ForEach(safe.unpaid) { DueBillRow(bill: $0) }
                    ForEach(safe.paid) { PaidBillRow(bill: $0) }
                } label: { ValueRow("Bills \(Self.span(safe))") { Text(Format.moneySigned(-safe.unpaidBills)).privacyMasked() } }
            }
            if !safe.debts.isEmpty {
                DisclosureGroup(isExpanded: $showsDebts) {
                    ForEach(safe.debts) { DebtDueRow(debt: $0) }
                } label: { ValueRow("Debts \(Self.span(safe))") { Text(Format.moneySigned(-safe.owed)).privacyMasked() } }
            }
            if safe.buffer > 0 { ValueRow("Safety buffer") { Text(Format.moneySigned(-safe.buffer)).privacyMasked() } }
            ValueRow("Safe to spend") { Text(Format.money(safe.safePool)).foregroundStyle(safe.safePool < 0 && !isHidden ? AppTheme.caution : AppTheme.ink).privacyMasked() }.fontWeight(.semibold)
            ValueRow("Split over \(safe.daysUntilPayday == 1 ? "1 day" : "\(safe.daysUntilPayday) days")") { Text("\(Format.money(safe.exactPace)) / day").privacyMasked() }.fontWeight(.semibold)
        } header: {
            SafeToSpendPaceLine(snapshot: safe).textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if safe.status == .tight, !isHidden { Text("It’s a little tight until \(safe.isPayday ? "payday" : Self.day(safe.lastDay)).").foregroundStyle(AppTheme.muted) }
                if !leftOut.isEmpty { Text("Not counted: \(leftOut.formatted(.list(type: .and))). Open Spendable accounts to choose what counts.").foregroundStyle(AppTheme.muted) }
                if !safe.undatedDebts.isEmpty {
                    let names = Array(Set(safe.undatedDebts.map(\.personName))).sorted().formatted(.list(type: .and))
                    Text("Debts without a pay-back date aren’t subtracted: \(names). Add a date to count them.").foregroundStyle(AppTheme.muted)
                }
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

    // MARK: Check until

    /// Three month ends to compare. A month that is nearly over is skipped.
    private var monthEnds: [Date] {
        let calendar = Calendar.current, now = Date.now, thisMonth = PaydaySchedule.endOfMonth(ahead: 0, from: now)
        let daysLeft = (calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: thisMonth)).day ?? 0) + 1
        let first = daysLeft >= 7 ? 0 : 1
        return (first..<first + 3).map { PaydaySchedule.endOfMonth(ahead: $0, from: now) }
    }

    private func checkUntil(_ safe: SafeToSpendSnapshot) -> some View {
        Section {
            ForEach(monthEnds, id: \.self) { end in
                monthButton(end, pace: snapshot(for: .flexible(through: end)).dailyPace, isSelected: Calendar.current.isDate(end, inSameDayAs: safe.lastDay))
            }
            DatePicker("Another date", selection: Binding(get: { safe.lastDay }, set: { payday = .flexible(through: $0) }),
                       in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
        } header: { Text("Check until").foregroundStyle(AppTheme.muted) }
    }

    private func monthButton(_ end: Date, pace: Decimal, isSelected: Bool) -> some View {
        Button { payday = .flexible(through: end) } label: {
            HStack(spacing: Space.s) {
                ValueRow("End of \(end.formatted(.dateTime.month(.wide)))") {
                    Text("\(Format.moneyWhole(pace)) / day").accessibilityLabel("\(Format.moneyWhole(pace)) a day").privacyMasked()
                }
                .foregroundStyle(AppTheme.ink)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(AppTheme.muted))
                    .contentTransition(.symbolEffect(.replace))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Forecast

    private func forecast(_ safe: SafeToSpendSnapshot) -> some View {
        let daily = DecimalStorage.decode(storedDaily)
        let forecast = daily > 0 ? calculator(payday).forecast(accounts: accounts, bills: bills, people: people, rate: market.usdRate) : nil
        return Section {
            savedAmount("Daily spending", prompt: "0", text: $dailyText, isTyping: $isTypingDaily, id: "daily")
            if let forecast {
                if isHidden { Text("Show balances to see the result.").foregroundStyle(AppTheme.muted) }
                else { outcomeLabel(forecast.outcome(spending: daily)) }
            }
        } header: { Text("How long will it last?").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Pays each bill and debt on its day, and counts on nothing new coming in.").foregroundStyle(AppTheme.muted)
                if let forecast, !forecast.uncounted.isEmpty {
                    Text("Not counted: \(forecast.uncounted.formatted(.list(type: .and))). There’s no exchange rate for dollar bills yet.").foregroundStyle(AppTheme.caution)
                } else if forecast != nil, safe.unpaid.allSatisfy({ $0.currencyCode == AppDefaults.baseCurrencyCode }), bills.contains(where: { $0.isActive && !$0.isInBaseCurrency }) {
                    // The sums show the rate only when they use it.
                    MarketStatus()
                }
            }
        }
    }

    private func outcomeLabel(_ outcome: MoneyForecast.Outcome) -> some View {
        let isShort = if case .notEvenToday = outcome { true } else { false }
        return Label(words(for: outcome), systemImage: isShort ? "exclamationmark.triangle" : "calendar")
            .foregroundStyle(isShort ? AppTheme.caution : AppTheme.ink).monospacedDigit().contentTransition(.opacity)
    }

    private func words(for outcome: MoneyForecast.Outcome) -> String {
        switch outcome {
        case let .lasts(end, days, stoppedBy):
            let lasts = "Lasts until \(end.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())) (\(days == 1 ? "1 day" : "\(days) days"))."
            return stoppedBy.map { "\(lasts) Then \(dueName($0)) is due and there isn’t enough for it." } ?? lasts
        case .beyond: return "Lasts more than 2 years."
        case let .notEvenToday(stoppedBy):
            return stoppedBy.map { "Not enough for today: \(dueName($0)) is due and there isn’t enough for it." } ?? "Not enough for today at this amount."
        }
    }

    /// The forecast gives a debt only its person's name.
    private func dueName(_ name: String) -> String {
        let isDebt = !bills.contains { $0.name == name } && people.contains { $0.displayName == name }
        return isDebt ? "your debt to \(name)" : name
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
        let limit = before.isPayday ? "before payday" : "until \(day(before.lastDay))"
        let over = before.safePool < 0 ? "You’re already \(Format.money(before.shortfall)) short \(limit)." : "That’s \(Format.money(after.shortfall)) more than is safe \(limit)."
        let savings = after.parked.filter { $0.balance > 0 }.map(\.name)
        return savings.isEmpty ? over : "\(over) It would mean dipping into \(savings.formatted(.list(type: .or)))."
    }

    // MARK: Payday and buffer

    private enum Rhythm: String, CaseIterable, Identifiable {
        case flexible = "Not fixed", kinsenas = "Kinsenas", monthly = "Monthly", biweekly = "2 weeks"
        var id: String { rawValue }
    }

    private var rhythm: Rhythm {
        switch payday {
        case .flexible: .flexible
        case .kinsenas: .kinsenas
        case .monthly: .monthly
        case .biweekly: .biweekly
        }
    }

    private func paydaySection(_ safe: SafeToSpendSnapshot) -> some View {
        Section {
            Picker("Payday", selection: Binding(get: { rhythm }, set: { choice in
                switch choice {
                case .flexible: payday = .flexible(through: PaydaySchedule.endOfMonth(ahead: 1))
                case .kinsenas: payday = .kinsenas
                case .monthly: payday = .monthly(day: 30)
                case .biweekly: payday = .biweekly(anchor: safe.nextPayday)
                }
            })) { ForEach(Rhythm.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            switch payday {
            case .flexible, .kinsenas: EmptyView()
            case let .monthly(day):
                Picker("Paid on day", selection: Binding(get: { day }, set: { payday = .monthly(day: $0) })) {
                    ForEach(1...31, id: \.self) { Text($0 == 31 ? "Last day" : $0.formatted()).tag($0) }
                }
            case let .biweekly(anchor):
                DatePicker("Any payday", selection: Binding(get: { anchor }, set: { payday = .biweekly(anchor: $0) }), displayedComponents: .date)
            }
        } header: { Text("Payday").foregroundStyle(AppTheme.muted) } footer: {
            Text(safe.isPayday ? "\(rhythmNote) Next payday: \(safe.nextPayday.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))." : rhythmNote).foregroundStyle(AppTheme.muted)
        }
    }

    private var rhythmNote: String {
        switch payday {
        case .flexible: "For stipends and other money without a date. Money you log raises the daily amount."
        case .kinsenas: "Every 15th and 30th, or the last day of February."
        case let .monthly(day): day > 28 && day < 31 ? "In shorter months, the last day." : "Once a month."
        case .biweekly: "Every 14 days."
        }
    }

    private var bufferSection: some View {
        Section {
            savedAmount("Safety buffer", prompt: "None", text: $bufferText, isTyping: $isTypingBuffer, id: "buffer")
        } footer: { Text("An amount to always leave untouched.").foregroundStyle(AppTheme.muted) }
    }

    /// A saved amount hides like a balance, but not under the fingers typing it.
    @ViewBuilder private func savedAmount(_ label: String, prompt: String, text: Binding<String>, isTyping: FocusState<Bool>.Binding, id: String) -> some View {
        if isHidden, !text.wrappedValue.isEmpty, !isTyping.wrappedValue { ValueRow(label) { Text(text.wrappedValue).privacyMasked() } }
        else { NumberField(label: label, unit: AppDefaults.baseCurrencyCode, prompt: prompt, text: text, isTyping: isTyping).id(id) }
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
#Preview("No fixed payday", traits: .fixedLayout(width: 1180, height: 1400)) {
    let settings = UserDefaults(suiteName: "PitakaPreviewFlexible") ?? .standard
    settings.set(PaydaySchedule.flexible(through: PaydaySchedule.endOfMonth(ahead: 1)).rawValue, forKey: PaydaySchedule.storageKey)
    settings.set("300", forKey: MoneyForecast.dailyAmountKey)
    return ModesPreview { PreviewContainer { SafeToSpendDetailSheet() } }.defaultAppStorage(settings)
}
#Preview("Largest text") { PreviewContainer { SafeToSpendDetailSheet() }.dynamicTypeSize(.accessibility5) }
