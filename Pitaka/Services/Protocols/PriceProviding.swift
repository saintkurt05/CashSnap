/// Coin prices in US dollars.
protocol CryptoPriceProviding: Sendable {
    func quotes(for coinIDs: [String]) async throws -> [CoinQuote]
    func search(_ query: String) async throws -> [CoinSummary]
}

/// The base currency per US dollar.
protocol FXRateProviding: Sendable {
    func usdRate() async throws -> FXQuote
}

/// What the app needs from a price source. Swap the implementation to route through a proxy.
typealias CryptoPriceService = CryptoPriceProviding & FXRateProviding
