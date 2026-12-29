/// Coin prices in US dollars.
protocol CryptoPriceProviding: Sendable {
    func quotes(for coinIDs: [String]) async throws -> [CoinMarketSnapshot]
    func search(_ query: String) async throws -> [CoinSummary]
}

/// Price history in US dollars. "Saved" answers come from this iPhone at once, whatever their age.
protocol CryptoChartProviding: Sendable {
    func series(for coinID: String, over timeframe: ChartTimeframe) async throws -> ChartSeries
    func savedSeries(for coinID: String, over timeframe: ChartTimeframe) async -> ChartSeries?
    func savedQuotes() async -> [CoinMarketSnapshot]
    func forgetSaved() async
}

/// The base currency per US dollar.
protocol FXRateProviding: Sendable {
    func usdRate() async throws -> FXQuote
}

/// What the app needs from a price source. Swap the implementation to route through a proxy.
typealias CryptoPriceService = CryptoPriceProviding & CryptoChartProviding & FXRateProviding
