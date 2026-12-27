import Foundation

/// Owned stablecoins and crypto added up. Watched coins never count.
struct CryptoSummary: Equatable {
    var stablecoinUSD: Decimal = 0
    var cryptoUSD: Decimal = 0
    /// Value-weighted 24h change, or nil unless every owned coin reports one.
    var change24hPercent: Decimal?
    var ownedCount = 0
    var missingPriceCount = 0
    var usesSamplePrices = false

    var totalUSD: Decimal { stablecoinUSD + cryptoUSD }

    init(_ assets: [AssetHolding]) {
        let owned = assets.filter { !$0.isWatchlistOnly }
        ownedCount = owned.count
        missingPriceCount = owned.filter { !$0.hasPrice }.count
        usesSamplePrices = owned.contains(where: \.isSamplePrice)

        var yesterday: Decimal? = 0
        for asset in owned {
            if asset.assetClass == .stablecoin { stablecoinUSD += asset.valueUSD } else { cryptoUSD += asset.valueUSD }
            if let change = asset.change24hPercent, change > -100, let sum = yesterday {
                yesterday = sum + asset.valueUSD / (1 + change / 100)
            } else {
                yesterday = nil
            }
        }
        if let yesterday, yesterday > 0 { change24hPercent = (totalUSD - yesterday) / yesterday * 100 }
    }
}
