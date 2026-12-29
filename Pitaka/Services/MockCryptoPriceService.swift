import Foundation

/// Fixed prices for previews, tests, and a first launch with no connection.
/// Everything it returns is flagged `isSample`, and the UI says so.
actor MockCryptoPriceService: CryptoPriceService {
    private let error: PriceServiceError?

    /// Rough rates per dollar. Add yours if previews need it.
    private static let rates = ["USD": "1", "PHP": "64.10", "EUR": "0.86", "GBP": "0.75", "SGD": "1.29", "AUD": "1.52", "CAD": "1.38", "INR": "88", "JPY": "150", "IDR": "16500"]

    static var sampleRate: Decimal? { rates[AppDefaults.baseCurrencyCode].flatMap { Decimal(string: $0) } }

    init(failingWith error: PriceServiceError? = nil) { self.error = error }

    private static let coins: [(id: String, symbol: String, name: String, price: String, change: String)] = [
        ("bitcoin", "BTC", "Bitcoin", "49199", "0.30"),
        ("ethereum", "ETH", "Ethereum", "1577.95", "1.12"),
        ("solana", "SOL", "Solana", "59.88", "0.15"),
        ("tether", "USDT", "Tether", "0.9993", "-0.01"),
        ("usd-coin", "USDC", "USDC", "0.9998", "0.00"),
        ("ripple", "XRP", "XRP", "1.05", "0.64"),
        ("binancecoin", "BNB", "BNB", "512.30", "-0.48"),
    ]

    func quotes(for coinIDs: [String]) async throws -> [CoinMarketSnapshot] {
        if let error { throw error }
        return Self.coins.filter { coinIDs.contains($0.id) }.map { SampleCharts.snapshot($0.id, price: Decimal(string: $0.price)!, change: Decimal(string: $0.change)!) }
    }

    func series(for coinID: String, over timeframe: ChartTimeframe) async throws -> ChartSeries {
        if let error { throw error }
        guard let coin = Self.coins.first(where: { $0.id == coinID }),
              let series = SampleCharts.series(coin.id, over: timeframe, price: Decimal(string: coin.price)!, change: Decimal(string: coin.change)!)
        else { throw PriceServiceError.badResponse }
        return series
    }
    func savedSeries(for coinID: String, over timeframe: ChartTimeframe) async -> ChartSeries? { nil }
    func savedQuotes() async -> [CoinMarketSnapshot] { [] }
    func forgetSaved() async {}

    func usdRate() async throws -> FXQuote {
        if let error { throw error }
        guard let rate = Self.sampleRate else { throw PriceServiceError.badResponse }
        return FXQuote(rate: rate, source: "Sample rate", publishedAt: .now, fetchedAt: .now, isSample: true)
    }

    func search(_ query: String) async throws -> [CoinSummary] {
        if let error { throw error }
        let key = query.trimmed.lowercased()
        return Self.coins.enumerated()
            .filter { $0.element.name.lowercased().contains(key) || $0.element.symbol.lowercased().contains(key) }
            .map { CoinSummary(id: $0.element.id, symbol: $0.element.symbol, name: $0.element.name, marketCapRank: $0.offset + 1) }
    }
}
