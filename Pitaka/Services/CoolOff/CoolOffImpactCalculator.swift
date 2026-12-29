import Foundation

/// What a price means in days of money and hours of work. Only works things out; never writes anything.
struct CoolOffImpactCalculator: Sendable {
    /// 365.25 / 12, the average length of a month.
    private static let daysPerMonth = Decimal(304_375) / 10_000

    /// Your pay per hour in the base currency. Nil when not set.
    var hourlyRate: Decimal? = nil

    /// `monthlySpending` is `Runway.monthlySpending`. A price of zero or less buys nothing, so it changes nothing.
    func impact(of price: Decimal, safeToSpend: SafeToSpendSnapshot, monthlySpending: Decimal?) -> CoolOffImpactSnapshot {
        let price = max(0, price), after = safeToSpend.simulatePurchase(price)
        // Multiplied first: dividing twice would round twice.
        let runwayDays = monthlySpending.flatMap { $0 > 0 ? price * Self.daysPerMonth / $0 : nil }
        let workHours = hourlyRate.flatMap { $0 > 0 ? price / $0 : nil }
        return CoolOffImpactSnapshot(price: price, paceBefore: safeToSpend.dailyPace, paceAfter: after.dailyPace, shortfallAfter: after.shortfall,
                                     runwayDays: runwayDays, workHours: workHours)
    }

    @MainActor
    func stats(for items: [CoolOffItem], now: Date = .now, calendar: Calendar = .current) -> CoolOffStats {
        var stats = CoolOffStats()
        for item in items where !isGone(item) {
            switch item.status {
            case .cooling:
                stats.activeCoolingCount += 1
                if item.isReady(at: now) { stats.readyToReviewCount += 1 }
            case .skipped:
                stats.skippedCount += 1
                stats.totalSavedAllTimePHP += item.estimatedPricePHP
                if let decided = item.decidedAt, calendar.isDate(decided, equalTo: now, toGranularity: .month) {
                    stats.totalSavedThisMonthPHP += item.estimatedPricePHP
                }
            case .bought: stats.boughtCount += 1
            }
        }
        return stats
    }

    /// A query can still hold an item for a moment after it was deleted. Once that is saved `isDeleted` is false again,
    /// and what gives it away is having been in a store without being in one now.
    @MainActor
    private func isGone(_ item: CoolOffItem) -> Bool {
        item.isDeleted || (item.modelContext == nil && item.persistentModelID.storeIdentifier != nil)
    }
}
