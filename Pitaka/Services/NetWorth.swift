import Foundation

/// Everything owned, in the base currency, split into three buckets.
struct NetWorth: Equatable {
    /// Cash, banks and e-wallets, parked pockets included.
    let liquid: Decimal
    /// Nil while there are coins but no exchange rate to convert them.
    let stablecoins: Decimal?
    let crypto: Decimal?

    /// Pass every account or only institutions; pockets are never counted twice.
    init(accounts: [Account], coins: CryptoSummary, rate: Decimal?) {
        func inBase(_ usd: Decimal) -> Decimal? { usd == 0 ? 0 : rate.map { usd * $0 } }
        liquid = accounts.filter { !$0.isPocket }.reduce(0) { $0 + $1.balance }
        stablecoins = inBase(coins.stablecoinUSD)
        crypto = inBase(coins.cryptoUSD)
    }

    func total(countingStablecoins: Bool = true, countingCrypto: Bool = true) -> Decimal {
        liquid + (countingStablecoins ? stablecoins ?? 0 : 0) + (countingCrypto ? crypto ?? 0 : 0)
    }
}
