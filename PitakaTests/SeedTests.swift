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
        for logo in AppDefaults.institutions.compactMap(\.logo) { #expect(UIImage(named: logo) != nil, "Missing \(logo)") }
    }
}
