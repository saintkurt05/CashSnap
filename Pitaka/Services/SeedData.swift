import Foundation
import SwiftData

/// Turns `AppDefaults` into records on first launch.
@MainActor
enum SeedData {
    static func installIfNeeded(in context: ModelContext, now: Date = .now) throws {
        // A ledger with an id was used before. If it has no accounts, the person deleted them, so they must not come back.
        guard try context.fetchCount(FetchDescriptor<Account>()) == 0, try context.fetchCount(FetchDescriptor<LedgerIdentity>()) == 0 else { return }

        var byName: [String: Account] = [:]
        for (index, seed) in AppDefaults.institutions.enumerated() {
            let institution = Account(name: seed.name, kind: seed.kind, isSpendable: seed.isSpendable, sortOrder: index)
            institution.logoName = seed.logo
            institution.cardStyle = seed.card
            context.insert(institution)
            byName[seed.name] = institution
            for (pocketIndex, pocketSeed) in seed.pockets.enumerated() {
                let pocket = Account(name: pocketSeed.name, kind: seed.kind, isSpendable: pocketSeed.isSpendable, sortOrder: pocketIndex)
                context.insert(pocket)
                pocket.parent = institution
                byName[pocketSeed.name] = pocket
            }
        }

        if AppDefaults.cryptoEnabled {
            for (index, seed) in AppDefaults.coins.enumerated() {
                context.insert(AssetHolding(coinID: seed.coinID, symbol: seed.symbol, name: seed.name,
                                            assetClass: seed.assetClass, sortOrder: index))
            }
        }

        for (index, seed) in AppDefaults.bills.enumerated() {
            let bill = RecurringBill(name: seed.name, category: seed.category, amount: seed.amount, currencyCode: seed.currencyCode,
                                     billingCycle: seed.cycle, dueDay: seed.dueDay, startDate: now,
                                     autoLogExpense: seed.autoLogExpense, sortOrder: index)
            bill.logoAssetName = seed.logo
            context.insert(bill)
            bill.fundingAccount = seed.fundingAccount.flatMap { byName[$0] }
        }
        try context.save()
    }

    /// Bills made before logos existed get theirs once, matched by the starter bill's name.
    static func addMissingLogos(in context: ModelContext, defaults: UserDefaults = .standard) throws {
        let key = "didAddBillLogos"
        guard !defaults.bool(forKey: key) else { return }
        let logos = Dictionary(AppDefaults.bills.compactMap { seed in seed.logo.map { (seed.name, $0) } }, uniquingKeysWith: { first, _ in first })
        for bill in try context.fetch(FetchDescriptor<RecurringBill>()) where bill.logoAssetName == nil && bill.logoImageData == nil {
            bill.logoAssetName = logos[bill.name]
        }
        try context.save()
        defaults.set(true, forKey: key)
    }

    static func eraseEverything(in context: ModelContext) throws {
        // Order matters: accounts and coins refuse deletion while transactions or pockets use them.
        // Their IOUs and repayments go with them.
        try context.fetch(FetchDescriptor<DebtPerson>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<CoolOffItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<SavingsGoal>()).forEach(context.delete)
        // A fresh ledger, not one with everything deleted: erasing here must never empty the other device.
        try context.fetch(FetchDescriptor<DeletedRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<LedgerIdentity>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<Transaction>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<RecurringBill>()).forEach(context.delete)
        try context.save()
        try context.fetch(FetchDescriptor<AssetHolding>()).forEach(context.delete)
        let accounts = try context.fetch(FetchDescriptor<Account>())
        let institutions = accounts.filter { !$0.isPocket }
        accounts.filter(\.isPocket).forEach(context.delete)
        try context.save()
        institutions.forEach(context.delete)
        try context.save()
        try installIfNeeded(in: context)
    }
}
