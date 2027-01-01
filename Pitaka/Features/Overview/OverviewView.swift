import SwiftData
import SwiftUI

/// The Overview tab: what you have, what you can spend, and what's coming up.
struct OverviewView: View {
    private enum Destination: Identifiable {
        case settings, safeToSpend, limits, review(Date)
        var id: String {
            switch self {
            case .settings: "settings"
            case .safeToSpend: "safeToSpend"
            case .limits: "limits"
            case let .review(month): "review-\(month.timeIntervalSince1970)"
            }
        }
    }

    /// Takes a new user to Accounts to enter starting balances.
    let openAccounts: () -> Void

    @Environment(MarketStore.self) private var market
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query(sort: [SortDescriptor(\Transaction.date, order: .reverse), SortDescriptor(\Transaction.createdAt, order: .reverse)]) private var transactions: [Transaction]
    @AppStorage("countsStablecoins") private var countsStablecoins = true
    @AppStorage("countsCrypto") private var countsCrypto = true
    @AppStorage(NetWorth.countsOwedKey) private var countsOwed = false
    @Query private var people: [DebtPerson]
    @Query private var coolOffs: [CoolOffItem]
    @Query private var goals: [SavingsGoal]
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var buffer = ""
    @AppStorage(CategoryLimits.storageKey) private var limits = CategoryLimits()
    @AppStorage(MoneyForecast.dailyAmountKey) private var dailyAmount = ""
    @State private var sheet: Destination?
    @State private var edit: EntryEdit?

    var body: some View {
        // Reading the phase redraws the screen on return, so "today" is never yesterday.
        let _ = scenePhase
        NavigationStack {
            sections
            .navigationTitle("Overview")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PrivacyButton()
                    // The Mac has a Settings window, under the app's own menu.
                    if Platform.isMac {
                        Button("Cool-off vault", systemImage: "hourglass") { navigation.isShowingVault = true }.help("Cool-off vault")
                        Button("Savings goals", systemImage: "target") { navigation.isShowingGoals = true }.help("Savings goals")
                    } else {
                        Menu("More", systemImage: "ellipsis.circle") {
                            Button("Cool-off vault", systemImage: "hourglass") { navigation.isShowingVault = true }
                            Button("Savings goals", systemImage: "target") { navigation.isShowingGoals = true }
                            AppearancePicker()
                            Button("Settings", systemImage: "gearshape") { sheet = .settings }
                        }
                    }
                }
            }
            .refreshable { await market.refresh(in: context) }
            .editsEntries($edit)
            .sheet(item: $sheet) { destination in
                switch destination {
                case .settings: NavigationStack { SettingsView() }
                case .safeToSpend: SafeToSpendDetailSheet()
                case .limits: CategoryLimitsSheet()
                case let .review(month): MonthReviewSheet(month: month)
                }
            }
        }
    }

    #if os(iOS)
    private var sections: some View {
        List {
            Group {
                netWorthSection
                owedSection
                safeToSpendSection
                coolOffSection
                goalsSection
                upcomingSection
                recentSection
                limitsSection
                monthSection
            }
            .themedRows()
        }
        .themedScreen()
    }
    #else
    /// The same sections as cards, side by side: what you have on the left, what you can spend on the right.
    private var sections: some View {
        ScrollView {
            HStack(alignment: .top, spacing: Space.xl) {
                column { netWorthSection; recentSection }
                column { safeToSpendSection; coolOffSection; goalsSection; runwaySection; owedSection; upcomingSection; limitsSection; monthSection }
            }
            .frame(maxWidth: 1200).padding(Space.xl).frame(maxWidth: .infinity)
        }
        .themedScreen()
    }

    /// One card per section.
    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(sections: content()) { section in
                VStack(alignment: .leading, spacing: Space.s) {
                    section.header.font(.headline)
                    VStack(alignment: .leading, spacing: Space.m) {
                        ForEach(section.content) { row in
                            row
                            if row.id != section.content.last?.id { Divider() }
                        }
                    }
                    .buttonStyle(.borderless).padding(Space.l).frame(maxWidth: .infinity, alignment: .leading).themedCard()
                    section.footer.font(.footnote)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var runwaySection: some View {
        if !transactions.isEmpty {
            let runway = Runway(transactions, spendable: accounts.spendableTotal)
            Section {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Survival runway").font(.subheadline).foregroundStyle(AppTheme.muted)
                    if let runway {
                        let period = runway.monthsCounted == 1 ? "last month" : "the last \(runway.monthsCounted) months"
                        if let months = runway.months {
                            Text(months >= 100 ? "Over 99 months" : "\(Format.quantity(months.rounded(.down, digits: 1))) months").font(.title2.weight(.semibold)).monospacedDigit().privacyMasked(width: 120)
                            // The amount ends the line, so its bar has nothing to run into.
                            HStack(spacing: Space.xs) {
                                Text("Monthly spending, \(period):")
                                Text(Format.money(runway.monthlySpending)).monospacedDigit().privacyMasked()
                            }
                            .font(.subheadline).foregroundStyle(AppTheme.muted)
                        } else {
                            Text(runway.monthsCounted == 1 ? "No spending \(period)" : "No spending in \(period)").font(.title2.weight(.semibold))
                        }
                    } else {
                        Text("Shows after one full calendar month of entries.").font(.subheadline).foregroundStyle(AppTheme.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
    #endif

    // MARK: Net worth

    private var netWorthSection: some View {
        let coins = CryptoSummary(assets)
        let worth = NetWorth(accounts: accounts, coins: coins, rate: market.usdRate, owedToYou: countsOwed ? DebtSummary(people).total : 0)
        return Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(netWorthTitle).font(.subheadline).foregroundStyle(AppTheme.muted)
                Text(Format.money(worth.total(countingStablecoins: countsStablecoins, countingCrypto: countsCrypto, countingOwed: countsOwed)))
                    .font(.system(.largeTitle, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                    .privacyMasked(width: 180)
            }
            .padding(.vertical, Space.s)
            .accessibilityElement(children: .combine)

            if AppDefaults.cryptoEnabled {
                ValueRow("Cash and banks") { Text(Format.money(worth.liquid)).privacyMasked() }
                bucketButton("Stablecoins", value: worth.stablecoins, isCounted: $countsStablecoins)
                bucketButton("Crypto", value: worth.crypto, isCounted: $countsCrypto)
            }
            if worth.owedToYou > 0 {
                NavigationLink { PeopleIOUView() } label: { ValueRow("Owed to you") { Text(Format.money(worth.owedToYou)).privacyMasked() } }
            }
        } footer: {
            if AppDefaults.cryptoEnabled {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if coins.missingPriceCount > 0 {
                        Text("\(coins.missingPriceCount) of \(coins.ownedCount) coins not counted: no price yet.").foregroundStyle(AppTheme.caution)
                    }
                    if coins.usesSamplePrices { Text("Coins use sample prices, not live ones.").foregroundStyle(AppTheme.caution) }
                    MarketStatus()
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: [countsStablecoins, countsCrypto])
    }

    /// Kept apart from net worth, unless Settings adds it there.
    @ViewBuilder private var owedSection: some View {
        let owed = DebtSummary(people)
        if owed.total > 0, !countsOwed {
            Section {
                NavigationLink { PeopleIOUView() } label: {
                    ValueRow("Owed to you, \(owed.peopleText)") { Text(Format.money(owed.total)).privacyMasked() }.font(.subheadline).foregroundStyle(AppTheme.muted)
                }
            }
        }
    }

    private var netWorthTitle: String {
        guard AppDefaults.cryptoEnabled else { return "Net worth" }
        return switch (countsStablecoins, countsCrypto) {
        case (true, true): "Net worth"
        case (true, false): "Net worth without crypto"
        case (false, true): "Net worth without stablecoins"
        case (false, false): "Net worth, cash and banks only"
        }
    }

    /// Tapping a bucket takes it out of the total and hides its value, so a market swing can't distract.
    private func bucketButton(_ name: String, value: Decimal?, isCounted: Binding<Bool>) -> some View {
        Button { isCounted.wrappedValue.toggle() } label: {
            HStack(spacing: Space.s) {
                ValueRow(name) {
                    if !isCounted.wrappedValue {
                        Text("Hidden").foregroundStyle(AppTheme.muted)
                    } else if let value {
                        Text(Format.money(value)).privacyMasked()
                    } else {
                        Text("No rate yet").foregroundStyle(AppTheme.muted)
                    }
                }
                Image(systemName: isCounted.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isCounted.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(AppTheme.muted))
                    .contentTransition(.symbolEffect(.replace))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .contentShape(.rect)
        }
        .rowButtonStyle()
        .sensoryFeedback(.selection, trigger: isCounted.wrappedValue)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCounted.wrappedValue ? .isSelected : [])
        .accessibilityHint(isCounted.wrappedValue ? "Hides \(name.lowercased()) from net worth" : "Counts \(name.lowercased()) in net worth")
    }

    // MARK: Safe to spend

    @ViewBuilder private var safeToSpendSection: some View {
        if transactions.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Start with your balances").font(.headline)
                    Text(accounts.postable.isEmpty ? "In Accounts, choose Add account for each place your money is in."
                         : "In Accounts, tap a card, then Actions, and choose Reconcile balance. Enter what the account holds today.")
                        .font(.subheadline).foregroundStyle(AppTheme.muted)
                }
                .padding(.vertical, Space.xs)
                Button("Go to Accounts", action: openAccounts)
            }
        } else {
            let calculator = SafeToSpendCalculator(payday: payday, buffer: DecimalStorage.decode(buffer), setAside: goals.setAsideTotal)
            let safe = calculator.snapshot(accounts: accounts, bills: bills, people: people, rate: market.usdRate)
            Section {
                Button { sheet = .safeToSpend } label: {
                    HStack(spacing: Space.s) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(safe.isPayday ? "Until payday, \(day(safe.nextPayday))" : "Until \(day(safe.lastDay))").font(.subheadline).foregroundStyle(AppTheme.muted)
                            Text(Format.money(safe.safePool)).font(.title2.weight(.semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                                .animation(.smooth(duration: 0.4), value: safe.safePool)
                                .privacyMasked(width: 120)
                            SafeToSpendPaceLine(snapshot: safe)
                            if !safe.uncounted.isEmpty {
                                Text("\(safe.uncounted.map(\.name).formatted(.list(type: .and))) not counted: no exchange rate yet.").font(.subheadline).foregroundStyle(AppTheme.caution)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
                    }
                    .padding(.vertical, Space.xs)
                    .contentShape(.rect)
                }
                .rowButtonStyle()
                .foregroundStyle(.primary)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows how this was worked out")
                forecastButton(calculator, safe)
            }
        }
    }

    /// How long the money lasts at the daily amount chosen in the sheet, or the way there.
    private func forecastButton(_ calculator: SafeToSpendCalculator, _ safe: SafeToSpendSnapshot) -> some View {
        let daily = DecimalStorage.decode(dailyAmount)
        return Button { sheet = .safeToSpend } label: {
            HStack(spacing: Space.s) {
                if daily > 0 {
                    let forecast = calculator.forecast(accounts: accounts, bills: bills, people: people, rate: market.usdRate)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        forecastRow(daily, forecast.outcome(spending: daily))
                        // Unless the row above already says so.
                        if !forecast.uncounted.isEmpty, safe.uncounted.isEmpty {
                            Text("\(forecast.uncounted.formatted(.list(type: .and))) not counted: no exchange rate yet.").foregroundStyle(AppTheme.caution)
                        }
                    }
                } else {
                    Text("How long will it last?")
                    Spacer(minLength: 0)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
            }
            .font(.subheadline)
            .contentShape(.rect)
        }
        .rowButtonStyle()
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .accessibilityHint(daily > 0 ? "Opens Safe to spend, where you can change the daily amount" : "Opens Safe to spend, where you can enter a daily amount")
    }

    @ViewBuilder private func forecastRow(_ daily: Decimal, _ outcome: MoneyForecast.Outcome) -> some View {
        let label = isHidden ? "At your daily amount" : "At \(Format.moneyShort(daily)) a day"
        let words = switch outcome {
        case let .lasts(through, _, _): "Lasts until \(day(through))"
        case .beyond: "Over 2 years"
        case .notEvenToday: "Not enough"
        }
        let color = if case .notEvenToday = outcome { AppTheme.caution } else { AppTheme.ink }
        // `ValueRow` keeps a value on one line, which is too narrow for these words at the largest sizes.
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(label).foregroundStyle(AppTheme.muted)
                Text(words).foregroundStyle(color).lineLimit(isHidden ? 1 : nil).privacyMasked()
            }
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ValueRow(label) { Text(words).foregroundStyle(color).privacyMasked() }.foregroundStyle(AppTheme.muted)
        }
    }

    /// "Jan 31", with the year once that could mean two different days.
    private func day(_ date: Date) -> String {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let nextYear = Calendar.current.date(byAdding: .year, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now
        return date.formatted(date >= nextYear ? style.year() : style)
    }

    // MARK: Cool-off vault

    /// One line, and only while something waits or was kept this month.
    @ViewBuilder private var coolOffSection: some View {
        let stats = CoolOffImpactCalculator().stats(for: coolOffs)
        if stats.activeCoolingCount > 0 || stats.totalSavedThisMonthPHP > 0 {
            Section {
                // Waiting ones turn ready on their own.
                TimelineView(.everyMinute) { timeline in
                    CoolOffPill(stats: CoolOffImpactCalculator().stats(for: coolOffs, now: timeline.date)) { navigation.isShowingVault = true }
                }
            }
        }
    }

    // MARK: Savings goals

    @ViewBuilder private var goalsSection: some View {
        if !goals.isEmpty {
            Section {
                Button { navigation.isShowingGoals = true } label: {
                    HStack(spacing: Space.s) {
                        ValueRow("Set aside for goals") { Text(Format.money(goals.setAsideTotal)).contentTransition(.numericText()).privacyMasked() }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                    }
                    .font(.subheadline).foregroundStyle(AppTheme.muted).frame(minHeight: Platform.rowHeight).contentShape(.rect)
                }
                .rowButtonStyle()
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens your savings goals")
            }
        }
    }

    // MARK: Lists

    private var upcomingSection: some View {
        let end = Calendar.current.date(byAdding: .day, value: AppDefaults.upcomingBillDays, to: .now) ?? .now
        let due = DueBill.unpaid(bills, through: end, rate: market.usdRate)
        return Section(muted: "Bills, next \(AppDefaults.upcomingBillDays) days") {
            if due.isEmpty { Text("Nothing due").foregroundStyle(AppTheme.muted) }
            ForEach(due) { DueBillRow(bill: $0, offersLogging: true) }
        }
    }

    @ViewBuilder private var recentSection: some View {
        if !transactions.isEmpty {
            Section(muted: "Recent") { ForEach(transactions.prefix(5)) { TransactionRow(transaction: $0).tapToEdit($0, with: $edit).asksIfRepayment($0) } }
        }
    }

    private var monthSection: some View {
        let current = MonthReview(transactions, month: .now), totals = current.totals
        let suggested = MonthReview.suggestedMonth(transactions)
        return Section(muted: "\(monthName(current.month)) so far") {
            if totals.isEmpty {
                Text("Nothing logged this month").foregroundStyle(AppTheme.muted)
            } else {
                ValueRow("Came in") { Text(Format.money(totals.income)).privacyMasked() }
                ValueRow("Spent") { Text(Format.money(totals.spent)).privacyMasked() }
                if totals.fees > 0 { ValueRow("Fees, included in spent") { Text(Format.money(totals.fees)).privacyMasked() } }
            }
            if suggested != current.month { reviewButton(suggested) }
            if !totals.isEmpty { reviewButton(current.month) }
            if !totals.isEmpty, limits.budgets(transactions).isEmpty { limitsButton("Set category limits") }
        }
    }

    /// Only once a limit is set. The way there is in the month's section.
    @ViewBuilder private var limitsSection: some View {
        let budgets = limits.budgets(transactions)
        if !budgets.isEmpty {
            Section(muted: "Limits, \(monthName(.now))") {
                ForEach(budgets) { CategoryBudgetRow(budget: $0) }
                limitsButton("Change limits")
            }
        }
    }

    private func limitsButton(_ title: String) -> some View {
        Button(title, systemImage: "gauge.with.dots.needle.33percent") { sheet = .limits }
    }

    private func reviewButton(_ month: Date) -> some View {
        Button("Review \(monthName(month))", systemImage: "calendar") { sheet = .review(month) }
    }

    private func monthName(_ date: Date) -> String { date.formatted(.dateTime.month(.wide)) }
}

#Preview("Overview: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 1300)) { ModesPreview { PreviewContainer { OverviewView {} } } }
#Preview("First launch, offline") { PreviewContainer(sampleActivity: false, failure: .offline) { OverviewView {} } }
