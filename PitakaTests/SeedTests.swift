import Foundation
import SwiftData
import Testing
import UIKit
@testable import Pitaka

/// Checks AppDefaults itself, so a typo in a fork's config fails here instead of in the app.
@MainActor
@Suite struct SeedTests {
    @Test func configurationIsConsistent() {
        let ids = AppDefaults.categories.map(\.id), coins = AppDefaults.coins.map(\.coinID)
        #expect(Set(ids).count == ids.count && Set(coins).count == coins.count)
        let names = AppDefaults.institutions.flatMap { [$0.name] + $0.pockets.map(\.name) }
        #expect(Set(names).count == names.count)
        let postable = AppDefaults.institutions.flatMap { $0.pockets.isEmpty ? [$0.name] : $0.pockets.map(\.name) }
        for bill in AppDefaults.bills {
            #expect(bill.amount > 0 && (1...31).contains(bill.dueDay))
            #expect([AppDefaults.baseCurrencyCode, "USD"].contains(bill.currencyCode))
            if let account = bill.fundingAccount { #expect(postable.contains(account), "\(bill.name) names an unknown account or a container") }
        }
        #expect(AppDefaults.transferFeePresets.allSatisfy { $0 >= 0 })
    }

    @Test func installsOnceAndEraseRestoresIt() throws {
        let container = try AppStore.makeContainer(inMemory: true)
        let context = container.mainContext
        func counts() throws -> [Int] {
            [try context.fetchCount(FetchDescriptor<Account>()), try context.fetchCount(FetchDescriptor<AssetHolding>()),
             try context.fetchCount(FetchDescriptor<RecurringBill>()), try context.fetchCount(FetchDescriptor<Pitaka.Transaction>())]
        }
        try SeedData.installIfNeeded(in: context)
        let fresh = try counts()
        #expect(fresh == [AppDefaults.institutions.reduce(0) { $0 + 1 + $1.pockets.count },
                          AppDefaults.cryptoEnabled ? AppDefaults.coins.count : 0, AppDefaults.bills.count, 0])
        try SeedData.installIfNeeded(in: context)
        #expect(try counts() == fresh)
        #expect(try context.fetch(FetchDescriptor<Account>()).allSatisfy { $0.balance == 0 })
        #expect(try context.fetch(FetchDescriptor<AssetHolding>()).allSatisfy(\.isWatchlistOnly))
        for bill in try context.fetch(FetchDescriptor<RecurringBill>()) {
            #expect(bill.schedule.unlogged(since: nil, through: .now.addingTimeInterval(-86_400)).isEmpty)
        }

        try SampleData.install(in: context)
        #expect(try counts()[3] > 10)
        try SeedData.eraseEverything(in: context)
        #expect(try counts() == fresh)
        #expect(try context.fetch(FetchDescriptor<Account>()).allSatisfy { $0.balance == 0 })
    }

    @Test func everyConfiguredLogoExists() {
        for logo in AppDefaults.institutions.compactMap(\.logo) + AppDefaults.accountLogos.map(\.assetName) { #expect(UIImage(named: logo) != nil, "Missing \(logo)") }
    }
}

/// The README promises these figures, and no one checks them again on another day.
@MainActor
@Suite struct ScreenshotDemoTests {
    @Test(arguments: ["2026-12-29", "2027-01-01", "2027-01-15", "2027-01-30", "2027-02-28", "2027-03-01", "2027-05-31", "2028-02-29"])
    func showsTheSameFiguresEveryDay(day: String) throws {
        // The figures are for the accounts this app ships with.
        guard AppDefaults.baseCurrencyCode == "PHP", AppDefaults.cryptoEnabled else { return }
        let container = try AppStore.makeContainer(inMemory: true), context = container.mainContext
        let suite = "ScreenshotDemoTests-\(day)", settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        for time in ["00:05", "13:00"] {
            let now = try #require(formatter.date(from: "\(day) \(time)"))
            try SeedData.eraseEverything(in: context)
            try ScreenshotDemo.install(in: context, settings: settings, now: now)

            let accounts = try context.fetch(FetchDescriptor<Account>()), rows = try context.fetch(FetchDescriptor<Pitaka.Transaction>())
            let buffer = DecimalStorage.decode(settings.string(forKey: SafeToSpendCalculator.bufferKey) ?? "")
            let safe = SafeToSpendCalculator(payday: AppDefaults.payday, buffer: buffer)
                .snapshot(accounts: accounts, bills: try context.fetch(FetchDescriptor<RecurringBill>()), rate: MockCryptoPriceService.sampleRate, now: now)
            #expect(safe.dailyPace == ScreenshotDemo.dailyPace && buffer > 0)
            let runway = try #require(Runway(rows, spendable: safe.spendablePool, now: now))
            #expect(runway.monthlySpending == ScreenshotDemo.monthlySpending && runway.months == Decimal(string: "5.4"))
            #expect(rows.allSatisfy { $0.date <= now })
            #expect(try Set(context.fetch(FetchDescriptor<AssetHolding>()).map(\.symbol)) == ["USDT", "BTC", "ETH", "SOL"])
            #expect(try context.fetchCount(FetchDescriptor<DebtEntry>()) == 2 && context.fetchCount(FetchDescriptor<CoolOffItem>()) == 1)
        }
    }
}
