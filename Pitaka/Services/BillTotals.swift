import Foundation

/// What active bills cost in an average month, in the base currency.
struct BillTotals: Equatable {
    private(set) var subscriptions: Decimal = 0
    private(set) var essentials: Decimal = 0
    /// Names of dollar bills left out because there is no exchange rate yet.
    private(set) var uncounted: [String] = []

    var total: Decimal { subscriptions + essentials }

    @MainActor
    init(_ bills: [RecurringBill], rate: Decimal?) {
        for bill in bills where bill.isActive {
            guard let amount = bill.amountInBase(usdRate: rate) else { uncounted.append(bill.name); continue }
            let monthly = bill.billingCycle.perMonth(amount)
            if bill.category.isEssential { essentials += monthly } else { subscriptions += monthly }
        }
    }
}

extension BillingCycle {
    /// 52 weeks or 1 year, spread over 12 months.
    func perMonth(_ amount: Decimal) -> Decimal {
        switch self {
        case .weekly: amount * 52 / 12
        case .monthly: amount
        case .yearly: amount / 12
        }
    }
}
