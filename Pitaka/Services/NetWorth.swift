import Foundation

/// Everything owned, in the base currency, split into three buckets.
struct NetWorth: Equatable {
    static let countsOwedKey = "countsOwedToYou"
    /// Cash, banks and e-wallets, parked pockets included and archived accounts left out.
    let liquid: Decimal
    /// Nil while there are coins but no exchange rate to convert them.
    let stablecoins: Decimal?
    let crypto: Decimal?
    /// Unpaid IOUs. Only counted when asked for, since the money may never come.
    let owedToYou: Decimal

    /// Pass every account or only institutions; pockets are never counted twice.
    init(accounts: [Account], coins: CryptoSummary, rate: Decimal?, owedToYou: Decimal = 0) {
        self.owedToYou = owedToYou
        func inBase(_ usd: Decimal) -> Decimal? { usd == 0 ? 0 : rate.map { usd * $0 } }
        liquid = accounts.filter { !$0.isPocket && !$0.isArchived }.reduce(0) { $0 + $1.balance }
        stablecoins = inBase(coins.stablecoinUSD)
        crypto = inBase(coins.cryptoUSD)
    }

    func total(countingStablecoins: Bool = true, countingCrypto: Bool = true, countingOwed: Bool = false) -> Decimal {
        liquid + (countingOwed ? owedToYou : 0) + (countingStablecoins ? stablecoins ?? 0 : 0) + (countingCrypto ? crypto ?? 0 : 0)
    }
}
