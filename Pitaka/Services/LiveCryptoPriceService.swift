import Foundation

/// CoinGecko for coins, Frankfurter for exchange rates with ExchangeRate-API as backup.
/// All three work without a key.
actor LiveCryptoPriceService: CryptoPriceService {
    private let transport: PriceTransport
    private let coinGecko: CoinGeckoClient
    private let charts: CryptoChartService
    private let baseCurrencyCode: String
    private let now: @Sendable () -> Date
    private let fxTTL: TimeInterval = 60 * 60

    private var fxCache: FXQuote?
    private var searchCache: [String: [CoinSummary]] = [:]

    /// `cacheDirectory` keeps charts between launches. Without one they last as long as the service.
    init(apiKey: String? = nil, baseCurrencyCode: String = AppDefaults.baseCurrencyCode, cacheDirectory: URL? = nil,
         transport: PriceTransport.Send? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        self.baseCurrencyCode = baseCurrencyCode
        self.now = now
        self.transport = transport.map(PriceTransport.init) ?? .live()
        coinGecko = CoinGeckoClient(apiKey: apiKey, transport: self.transport, now: now)
        charts = CryptoChartService(client: coinGecko, directory: cacheDirectory, now: now)
    }

    func quotes(for coinIDs: [String]) async throws -> [CoinMarketSnapshot] { try await charts.quotes(for: coinIDs) }
    func series(for coinID: String, over timeframe: ChartTimeframe) async throws -> ChartSeries { try await charts.series(for: coinID, over: timeframe) }
    func savedQuotes() async -> [CoinMarketSnapshot] { await charts.savedQuotes() }
    func savedSeries(for coinID: String, over timeframe: ChartTimeframe) async -> ChartSeries? { await charts.savedSeries(for: coinID, over: timeframe) }
    func forgetSaved() async { await charts.forgetSaved() }

    func usdRate() async throws -> FXQuote {
        // A fixed publish date, or every refresh would be saved as a new rate.
        if baseCurrencyCode == "USD" { return FXQuote(rate: 1, source: "US dollar", publishedAt: Date(timeIntervalSince1970: 0), fetchedAt: now()) }
        if let fxCache, now().timeIntervalSince(fxCache.fetchedAt) < fxTTL { return fxCache }
        let quote: FXQuote
        do {
            quote = try await frankfurter()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            quote = try await exchangeRateAPI()
        }
        fxCache = quote
        return quote
    }

    func search(_ query: String) async throws -> [CoinSummary] {
        let key = query.trimmed.lowercased()
        guard !key.isEmpty else { return [] }
        if let cached = searchCache[key] { return cached }
        let coins = try await coinGecko.get(SearchResponse.self, "search", query: ["query": key]).coins.prefix(25).map {
            CoinSummary(id: $0.id, symbol: $0.symbol.uppercased(), name: $0.name, marketCapRank: $0.market_cap_rank)
        }
        searchCache[key] = coins
        return coins
    }

    // MARK: Providers

    private func frankfurter() async throws -> FXQuote {
        let data = try await fetch("https://api.frankfurter.dev/v1/latest?base=USD&symbols=\(baseCurrencyCode)")
        let body = try decode(FrankfurterResponse.self, from: data)
        guard let rate = body.rates[baseCurrencyCode], rate > 0,
              let published = try? Date(body.date, strategy: .iso8601.year().month().day()) else { throw PriceServiceError.badResponse }
        return FXQuote(rate: rate, source: "Frankfurter", publishedAt: published, fetchedAt: now())
    }

    private func exchangeRateAPI() async throws -> FXQuote {
        let data = try await fetch("https://open.er-api.com/v6/latest/USD")
        let body = try decode(ExchangeRateResponse.self, from: data)
        guard let rate = body.rates[baseCurrencyCode], rate > 0 else { throw PriceServiceError.badResponse }
        return FXQuote(rate: rate, source: "ExchangeRate-API",
                       publishedAt: Date(timeIntervalSince1970: body.time_last_update_unix), fetchedAt: now())
    }

    private func fetch(_ url: String) async throws -> Data {
        let (data, response) = try await transport.send(URLRequest(url: URL(string: url)!))
        guard response.statusCode == 200 else { throw PriceServiceError.badResponse }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw PriceServiceError.badResponse }
    }
}

private struct SearchResponse: Decodable, Sendable {
    struct Coin: Decodable, Sendable { var id: String; var symbol: String; var name: String; var market_cap_rank: Int? }
    var coins: [Coin]
}
private struct FrankfurterResponse: Decodable { var date: String; var rates: [String: Decimal] }
private struct ExchangeRateResponse: Decodable { var time_last_update_unix: TimeInterval; var rates: [String: Decimal] }
