import Foundation
import SwiftData

/// A coin that is either owned or only watched. `quantity`, `averageBuyPriceUSD` and
/// `realizedPnLUSD` are written by `LedgerService`, which replays the coin's trades.
@Model
final class AssetHolding {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var coinID: String
    var symbol: String
    var name: String
    private(set) var assetClassRaw: String
    /// Watched coins are always worth zero in totals.
    var isWatchlistOnly: Bool
    var sortOrder: Int
    var createdAt: Date
    var priceUpdatedAt: Date?
    /// True while the only price available is the bundled sample, not a market price.
    var isSamplePrice: Bool
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""

    private(set) var quantityRaw: String
    private(set) var averageBuyPriceUSDRaw: String
    private(set) var realizedPnLUSDRaw: String
    private(set) var currentPriceUSDRaw: String
    private(set) var change24hPercentRaw: String?

    @Relationship(deleteRule: .deny, inverse: \Transaction.asset)
    var trades: [Transaction] = []

    init(coinID: String, symbol: String, name: String, assetClass: AssetClass = .crypto, isWatchlistOnly: Bool = true, sortOrder: Int = 0) {
        id = UUID()
        self.coinID = coinID
        self.symbol = symbol.uppercased()
        self.name = name
        assetClassRaw = assetClass.rawValue
        self.isWatchlistOnly = isWatchlistOnly
        self.sortOrder = sortOrder
        createdAt = .now
        isSamplePrice = false
        quantityRaw = "0"
        averageBuyPriceUSDRaw = "0"
        realizedPnLUSDRaw = "0"
        currentPriceUSDRaw = "0"
    }

    var assetClass: AssetClass {
        get { AssetClass(rawValue: assetClassRaw) ?? .crypto }
        set { assetClassRaw = newValue.rawValue }
    }
    var quantity: Decimal {
        get { DecimalStorage.decode(quantityRaw) }
        set { quantityRaw = DecimalStorage.encode(newValue) }
    }
    var averageBuyPriceUSD: Decimal {
        get { DecimalStorage.decode(averageBuyPriceUSDRaw) }
        set { averageBuyPriceUSDRaw = DecimalStorage.encode(newValue) }
    }
    var realizedPnLUSD: Decimal {
        get { DecimalStorage.decode(realizedPnLUSDRaw) }
        set { realizedPnLUSDRaw = DecimalStorage.encode(newValue) }
    }
    var currentPriceUSD: Decimal {
        get { DecimalStorage.decode(currentPriceUSDRaw) }
        set { currentPriceUSDRaw = DecimalStorage.encode(newValue) }
    }
    var change24hPercent: Decimal? {
        get { DecimalStorage.decode(change24hPercentRaw) }
        set { change24hPercentRaw = DecimalStorage.encode(newValue) }
    }

    var hasPrice: Bool { currentPriceUSD > 0 }
    /// Zero for watched coins, so they can never reach net worth.
    var valueUSD: Decimal { isWatchlistOnly ? 0 : quantity * currentPriceUSD }
    var costBasisUSD: Decimal { quantity * averageBuyPriceUSD }
    var unrealizedPnLUSD: Decimal { hasPrice ? valueUSD - costBasisUSD : 0 }
    var unrealizedPnLPercent: Decimal? {
        guard hasPrice, costBasisUSD > 0 else { return nil }
        return unrealizedPnLUSD / costBasisUSD * 100
    }
}
