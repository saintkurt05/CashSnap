import Foundation

/// CoinGecko for coins, Frankfurter for exchange rates with ExchangeRate-API as backup.
/// All three work without a key.
actor LiveCryptoPriceService: CryptoPriceService {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let transport: Transport
    private let apiKey: String?
    private let baseCurrencyCode: String
    private let now: @Sendable () -> Date
    private let quoteTTL: TimeInterval = 60
    private let fxTTL: TimeInterval = 60 * 60

    /// Remembers coins without a price too, so one delisted coin doesn't defeat the cache.
    private var quoteCache: [String: (quote: CoinQuote?, fetchedAt: Date)] = [:]
    private var fxCache: FXQuote?
    private var searchCache: [String: [CoinSummary]] = [:]
    private var blockedUntil: Date?
    private var consecutiveLimits = 0

    init(apiKey: String? = nil, baseCurrencyCode: String = AppDefaults.baseCurrencyCode,
         transport: Transport? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        self.baseCurrencyCode = baseCurrencyCode
        self.apiKey = apiKey
        self.now = now
        if let transport {
            self.transport = transport
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 10
            let session = URLSession(configuration: configuration)
            self.transport = { try await session.data(for: $0) }
        }
    }

    func quotes(for coinIDs: [String]) async throws -> [CoinQuote] {
        let ids = Set(coinIDs)
        guard !ids.isEmpty else { return [] }
        let fresh = ids.compactMap { quoteCache[$0] }.filter { now().timeIntervalSince($0.fetchedAt) < quoteTTL }
        if fresh.count == ids.count { return fresh.compactMap(\.quote) }

        let data = try await coinGecko("coins/markets", query: [
            "vs_currency": "usd", "ids": ids.sorted().joined(separator: ","), "per_page": "250",
        ])
        let rows = try decode([MarketRow].self, from: data)
        let fetchedAt = now()
        let quotes = rows.compactMap { row -> CoinQuote? in
            guard let price = row.current_price else { return nil }
            return CoinQuote(coinID: row.id, priceUSD: price, change24hPercent: row.price_change_percentage_24h, updatedAt: fetchedAt)
        }
        for id in ids { quoteCache[id] = (quotes.first { $0.coinID == id }, fetchedAt) }
        return quotes
    }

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
        let data = try await coinGecko("search", query: ["query": key])
        let coins = try decode(SearchResponse.self, from: data).coins.prefix(25).map {
            CoinSummary(id: $0.id, symbol: $0.symbol.uppercased(), name: $0.name, marketCapRank: $0.market_cap_rank)
        }
        searchCache[key] = coins
        return coins
    }

    // MARK: Providers

    private func coinGecko(_ path: String, query: [String: String]) async throws -> Data {
        if let blockedUntil, blockedUntil > now() { throw PriceServiceError.rateLimited(until: blockedUntil) }
        var components = URLComponents(string: "https://api.coingecko.com/api/v3/\(path)")!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "x-cg-demo-api-key") }

        let (data, response) = try await send(request)
        if response.statusCode == 429 {
            consecutiveLimits += 1
            let backoff = min(60 * pow(2, Double(consecutiveLimits - 1)), 600)
            let advised = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 0
            let until = now().addingTimeInterval(max(backoff, advised))
            blockedUntil = until
            throw PriceServiceError.rateLimited(until: until)
        }
        guard response.statusCode == 200 else { throw PriceServiceError.badResponse }
        consecutiveLimits = 0
        blockedUntil = nil
        return data
    }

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
        let (data, response) = try await send(URLRequest(url: URL(string: url)!))
        guard response.statusCode == 200 else { throw PriceServiceError.badResponse }
        return data
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse else { throw PriceServiceError.badResponse }
            return (data, http)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw PriceServiceError.offline
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw PriceServiceError.badResponse }
    }
}

private struct MarketRow: Decodable {
    var id: String
    var current_price: Decimal?
    var price_change_percentage_24h: Decimal?
}
private struct SearchResponse: Decodable {
    struct Coin: Decodable { var id: String; var symbol: String; var name: String; var market_cap_rank: Int? }
    var coins: [Coin]
}
private struct FrankfurterResponse: Decodable { var date: String; var rates: [String: Decimal] }
private struct ExchangeRateResponse: Decodable { var time_last_update_unix: TimeInterval; var rates: [String: Decimal] }
