import Foundation
import Observation
import SwiftData

/// `-screenshot-demo`: invented Philippine data that always shows the same figures, for README screenshots. Nothing in it
/// is real, and it touches nothing real: the ledger is in memory, the settings are its own, and sync is a stand-in.
///
/// `-demo-screen overview|accounts|crypto|sync` opens on a screen, and `-appAppearance light|dark` sets the look.
@MainActor
enum ScreenshotDemo {
    enum Screen: String { case overview, accounts, crypto, sync }

    nonisolated static let settingsSuite = "PitakaScreenshotDemo"
    /// What the figures below add up to, whatever day it is.
    static let dailyPace: Decimal = 680, monthlySpending: Decimal = 18_500

    static let screen: Screen? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard AppConfiguration.isScreenshotDemo, let index = arguments.firstIndex(of: "-demo-screen"), index + 1 < arguments.count else { return nil }
        return Screen(rawValue: arguments[index + 1])
    }()

    static func open(_ navigation: AppNavigation) {
        switch screen {
        case .accounts, .crypto: navigation.screen = .accounts
        case .sync: navigation.isSyncing = true
        case .overview, nil: break
        }
    }

    /// The coin whose chart starts open.
    static func coin(in context: ModelContext) -> AssetHolding? {
        guard screen == .crypto else { return nil }
        return try? context.fetch(FetchDescriptor<AssetHolding>(sortBy: [SortDescriptor(\.sortOrder)])).first { $0.assetClass == .crypto && !$0.isWatchlistOnly }
    }

    static func install(in context: ModelContext, settings: UserDefaults = AppConfiguration.defaults, now: Date = .now, calendar: Calendar = .current) throws {
        let ledger = LedgerService(context: context), rate = MockCryptoPriceService.sampleRate ?? 1
        func ago(_ days: Int, hour: Int = 12) -> Date {
            let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
            return min(now, calendar.date(byAdding: .hour, value: hour, to: day) ?? day)
        }
        let accounts = try context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)])).filter { !$0.isPocket }.flatMap { $0.isContainer ? $0.sortedPockets : [$0] }
        let spendable = accounts.filter(\.isSpendable), parked = accounts.filter { !$0.isSpendable }
        guard let thisMonth = calendar.dateInterval(of: .month, for: now)?.start, let cash = spendable.first, let wallet = spendable.last else { return }
        let bank = spendable.dropFirst().first ?? cash, daily = spendable.dropFirst(2).first ?? cash

        // Three full months that each cost exactly `monthlySpending`, for the runway.
        let usual: [(category: String, amount: Decimal, day: Int, account: Account, note: String)] = [
            ("other", 8_500, 3, bank, "Rent"), ("groceries", 3_150, 6, bank, ""), ("food", 2_980, 9, wallet, ""), ("transport", 1_420, 12, daily, ""),
            ("other", 299, 16, wallet, "Mobile load"), ("fun", 690, 19, wallet, ""), ("health", 480, 22, cash, ""), ("shopping", 981, 25, daily, ""),
        ]
        for back in 1...3 {
            guard let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) else { continue }
            func day(_ number: Int) -> Date { calendar.date(byAdding: DateComponents(day: number - 1, hour: 12), to: month) ?? month }
            for row in usual { try ledger.save(TransactionDraft(type: .expense, amount: row.amount, date: day(row.day), account: row.account, categoryID: row.category, note: row.note)) }
            for payday in [15, 28] { try ledger.save(TransactionDraft(type: .income, amount: 13_500, date: day(payday), account: bank, categoryID: "salary")) }
        }

        // The last few days. On the 1st of a month all of it is today, so earlier months keep their totals.
        func recent(_ days: Int, _ hour: Int) -> Date { max(ago(days, hour: hour), thisMonth) }
        try ledger.save(TransactionDraft(type: .expense, amount: 185, date: recent(0, 0), account: daily, categoryID: "food", note: "Lunch"))
        try ledger.save(TransactionDraft(type: .expense, amount: 240, date: recent(1, 18), account: wallet, categoryID: "transport", note: "Grab"))
        try ledger.save(TransactionDraft(type: .expense, amount: 1_260, date: recent(2, 17), account: bank, categoryID: "groceries"))
        try ledger.save(TransactionDraft(type: .transfer, amount: 2_000, date: recent(3, 9), account: bank, destinationAccount: wallet, feeAmount: 15))
        try ledger.save(TransactionDraft(type: .income, amount: 4_500, date: recent(4, 10), account: daily, categoryID: "freelance"))

        // Bought before the months that count.
        guard let start = calendar.date(byAdding: .month, value: -4, to: thisMonth) else { return }
        let coins = try context.fetch(FetchDescriptor<AssetHolding>())
        for (symbol, quantity, price) in [("USDT", "250", "1"), ("BTC", "0.0125", "45200"), ("ETH", "0.18", "1490"), ("SOL", "4.5", "61.4")] {
            guard let coin = coins.first(where: { $0.symbol == symbol }), let quantity = Decimal(string: quantity), let price = Decimal(string: price) else { continue }
            try ledger.save(TransactionDraft(type: .cryptoBuy, amount: (quantity * price * rate).rounded(.plain, digits: 2), date: start.addingTimeInterval(86_400), account: bank, asset: coin,
                                             assetQuantity: quantity, fxRateUsed: rate, marketFXRate: rate))
        }
        for coin in coins where coin.isWatchlistOnly { context.delete(coin) }

        for (name, category, amount, days) in [("Mobile Load", BillCategory.mobileLoad, 299, 2), ("Rent", .rent, 8_500, 4)] {
            let due = calendar.date(byAdding: .day, value: days, to: now) ?? now
            let bill = RecurringBill(name: name, category: category, amount: Decimal(amount), dueDay: calendar.component(.day, from: due), startDate: now, sortOrder: 100)
            context.insert(bill)
            bill.fundingAccount = bank
        }
        context.insert(CoolOffItem(title: "Wireless earbuds", estimatedPricePHP: 2_490, sourceNote: "Shopee sale", now: now.addingTimeInterval(-17 * 3600)))
        try context.save()

        let debts = DebtLedgerService(context: context)
        try debts.save(DebtDraft(personName: "Juan", amount: 1_000, reason: "Samgyup split", date: ago(6)))
        try debts.save(DebtDraft(personName: "Ate Mia", amount: 2_450, reason: "Concert ticket", date: ago(12), dueDate: calendar.date(byAdding: .day, value: 5, to: now)))

        // Last, and dated first: an opening balance that makes today's balance come out as listed. 99,900 is 5.4 months.
        for (group, amounts) in [(spendable, ["3250", "62480.50", "14869.50", "19300"]), (parked, ["64200.25", "18750"])] {
            for (account, amount) in zip(group, amounts) {
                guard let amount = Decimal(string: amount), account.balance != amount else { continue }
                try ledger.reconcile(account, actualBalance: amount, note: "Starting balance", date: start)
            }
        }

        // Paydays move closer every day. An emergency buffer takes up the difference.
        let safe = SafeToSpendCalculator(payday: AppDefaults.payday, calendar: calendar)
            .snapshot(accounts: try context.fetch(FetchDescriptor<Account>()), bills: try context.fetch(FetchDescriptor<RecurringBill>()), rate: rate, now: now)
        let buffer: String = DecimalStorage.encode(max(0, safe.safePool - dailyPace * Decimal(safe.daysUntilPayday)))
        settings.set(buffer, forKey: SafeToSpendCalculator.bufferKey)
    }
}

/// The fixed sample prices, shown the way live ones are. Only for the demo, where no figure is real.
struct ScreenshotDemoPrices: CryptoPriceProviding, CryptoChartProviding, FXRateProviding {
    private let samples = MockCryptoPriceService()

    func quotes(for coinIDs: [String]) async throws -> [CoinMarketSnapshot] {
        try await samples.quotes(for: coinIDs).map {
            var quote = $0
            quote.isSample = false
            return quote
        }
    }
    func search(_ query: String) async throws -> [CoinSummary] { try await samples.search(query) }
    func series(for coinID: String, over timeframe: ChartTimeframe) async throws -> ChartSeries {
        let series = try await samples.series(for: coinID, over: timeframe)
        return ChartSeries(coinID: coinID, timeframe: timeframe, points: series.points, fetchedAt: series.fetchedAt) ?? series
    }
    func savedSeries(for coinID: String, over timeframe: ChartTimeframe) async -> ChartSeries? { nil }
    func savedQuotes() async -> [CoinMarketSnapshot] { [] }
    func forgetSaved() async {}
    func usdRate() async throws -> FXQuote {
        var quote = try await samples.usdRate()
        (quote.isSample, quote.source) = (false, "Demo rate")
        return quote
    }
}

/// A finished sync with an invented device. The real service would look for, and show, devices nearby.
@MainActor
@Observable
final class ScreenshotDemoSync: PeerSyncTransporting {
    private static let peerName = Platform.isMac ? "iPhone 13" : "MacBook Pro"
    private(set) var state = PeerSyncState.upToDate(SyncMergeReport(addedTransactions: 4, mergedIOUs: 1, syncedAt: .now), peerName: peerName)
    private(set) var nearby = [NearbyPeer(id: "demo", name: peerName, isTrusted: true)]
    private(set) var trusted = [TrustedPeer(id: "demo", name: peerName, pairedAt: .now, lastSyncedAt: .now)]
    var staysReady = true

    func start() {}
    func stop() {}
    func setActive(_ isActive: Bool) {}
    func connect(to peerID: String) {}
    func syncNow() {}
    func confirmPairing(_ matches: Bool) {}
    func choose(_ choice: LedgerChoice) {}
    func cancel() {}
    func revoke(_ peerID: String) {}
}
