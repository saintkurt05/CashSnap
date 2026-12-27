import SwiftData
import SwiftUI

/// The Overview tab: what you have, what you can spend, and what's coming up.
struct OverviewView: View {
    private enum Destination: Identifiable {
        case settings, review(Date)
        var id: String {
            switch self {
            case .settings: "settings"
            case let .review(month): "review-\(month.timeIntervalSince1970)"
            }
        }
    }

    /// Takes a new user to Accounts to enter starting balances.
    let openAccounts: () -> Void

    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query(sort: [SortDescriptor(\Transaction.date, order: .reverse), SortDescriptor(\Transaction.createdAt, order: .reverse)]) private var transactions: [Transaction]
    @AppStorage("countsStablecoins") private var countsStablecoins = true
    @AppStorage("countsCrypto") private var countsCrypto = true
    @State private var sheet: Destination?

    var body: some View {
        // Reading the phase redraws the screen on return, so "today" is never yesterday.
        let _ = scenePhase
        NavigationStack {
            List {
                Group {
                    netWorthSection
                    safeToSpendSection
                    upcomingSection
                    recentSection
                    monthSection
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Overview")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PrivacyButton()
                    Menu("More", systemImage: "ellipsis.circle") {
                        AppearancePicker()
                        Button("Settings", systemImage: "gearshape") { sheet = .settings }
                    }
                }
            }
            .refreshable { await market.refresh(in: context) }
            .sheet(item: $sheet) { destination in
                switch destination {
                case .settings: NavigationStack { SettingsView() }
                case let .review(month): MonthReviewSheet(month: month)
                }
            }
        }
    }

    // MARK: Net worth

    private var netWorthSection: some View {
        let coins = CryptoSummary(assets)
        let worth = NetWorth(accounts: accounts, coins: coins, rate: market.usdRate)
        return Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(netWorthTitle).font(.subheadline).foregroundStyle(AppTheme.muted)
                Text(Format.money(worth.total(countingStablecoins: countsStablecoins, countingCrypto: countsCrypto)))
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
                    Text("In Accounts, tap a card, then Actions, and choose Reconcile balance. Enter what the account holds today.")
                        .font(.subheadline).foregroundStyle(AppTheme.muted)
                }
                .padding(.vertical, Space.xs)
                Button("Go to Accounts", action: openAccounts)
            }
        } else {
            let safe = SafeToSpend(accounts: accounts, bills: bills, rate: market.usdRate)
            Section {
                NavigationLink { SafeToSpendView() } label: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Safe to spend").font(.subheadline).foregroundStyle(AppTheme.muted)
                        Text(Format.money(safe.amount)).font(.title2.weight(.semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                            .privacyMasked(width: 120)
                        safeToSpendNote(safe)
                    }
                    .padding(.vertical, Space.xs)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private func safeToSpendNote(_ safe: SafeToSpend) -> some View {
        Group {
            if safe.amount < 0 {
                Label(safe.bills.isEmpty ? "Your spendable accounts are below zero." : "Bills this month are more than you have to spend.", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
            } else if safe.bills.isEmpty {
                Text("No unpaid bills left this month").foregroundStyle(AppTheme.muted)
            } else {
                Text("After \(safe.bills.count == 1 ? "1 unpaid bill" : "\(safe.bills.count) unpaid bills") this month").foregroundStyle(AppTheme.muted)
            }
            if !safe.uncounted.isEmpty {
                Text("\(safe.uncounted.map(\.name).formatted(.list(type: .and))) not counted: no exchange rate yet.").foregroundStyle(AppTheme.caution)
            }
        }
        .font(.subheadline)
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
            Section(muted: "Recent") { ForEach(transactions.prefix(5)) { TransactionRow(transaction: $0) } }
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
        }
    }

    private func reviewButton(_ month: Date) -> some View {
        Button("Review \(monthName(month))", systemImage: "calendar") { sheet = .review(month) }
    }

    private func monthName(_ date: Date) -> String { date.formatted(.dateTime.month(.wide)) }
}

#Preview("Overview: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 1300)) { ModesPreview { PreviewContainer { OverviewView {} } } }
#Preview("First launch, offline") { PreviewContainer(sampleActivity: false, failure: .offline) { OverviewView {} } }
