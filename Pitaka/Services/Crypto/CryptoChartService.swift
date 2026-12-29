import Foundation

/// CoinGecko prices and price history, kept in memory and on disk so moving between timeframes costs nothing.
/// Everything is thinned before it is kept: a chart never draws more than `pointLimit` points.
actor CryptoChartService {
    static let pointLimit = 160
    private static let sparklineLimit = 48
    private let quoteLifetime: TimeInterval = 60

    private let client: CoinGeckoClient
    private let now: @Sendable () -> Date
    private let disk: ChartDisk?
    /// Remembers coins without a price too, so one delisted coin doesn't defeat the cache.
    private var quoteCache: [String: (quote: CoinMarketSnapshot?, fetchedAt: Date)] = [:]
    private var seriesCache: [String: ChartSeries] = [:]

    init(client: CoinGeckoClient, directory: URL? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        self.client = client
        self.now = now
        disk = directory.map(ChartDisk.init)
    }

    // MARK: All coins at once

    /// Price, day range, market size and seven days of prices for every coin, in one request.
    func quotes(for coinIDs: [String]) async throws -> [CoinMarketSnapshot] {
        let ids = Set(coinIDs)
        guard !ids.isEmpty else { return [] }
        let fresh = ids.compactMap { quoteCache[$0] }.filter { now().timeIntervalSince($0.fetchedAt) < quoteLifetime }
        if fresh.count == ids.count { return fresh.compactMap(\.quote) }

        let rows = try await client.get([MarketRow].self, "coins/markets", query: [
            "vs_currency": "usd", "ids": ids.sorted().joined(separator: ","), "per_page": "250", "sparkline": "true",
        ])
        let fetchedAt = now()
        let quotes = rows.compactMap { $0.snapshot(at: fetchedAt, limit: Self.sparklineLimit) }
        for id in ids { quoteCache[id] = (quotes.first { $0.coinID == id }, fetchedAt) }
        disk?.write(quotes, as: "quotes")
        return quotes
    }

    /// The last prices this iPhone fetched, for a launch without a connection.
    func savedQuotes() -> [CoinMarketSnapshot] { disk?.read([CoinMarketSnapshot].self, from: "quotes") ?? [] }

    // MARK: One coin over time

    func series(for coinID: String, over timeframe: ChartTimeframe) async throws -> ChartSeries {
        if let saved = savedSeries(for: coinID, over: timeframe), saved.isCurrent(at: now()) { return saved }
        let days = timeframe.requestDays(now: now())
        let points = try await client.get(MarketChart.self, "coins/\(coinID)/market_chart", query: ["vs_currency": "usd", "days": String(days)]).points
        let fetchedAt = now()
        // One reply fills every chart it covers. Without a key, CoinGecko allows only a handful of requests a minute.
        for covered in ChartTimeframe.allCases where covered.requestDays(now: fetchedAt) == days {
            let own = covered.trim(points, now: fetchedAt).thinned(to: Self.pointLimit, by: \.price)
            guard let series = ChartSeries(coinID: coinID, timeframe: covered, points: own, fetchedAt: fetchedAt) else { throw PriceServiceError.badResponse }
            let key = key(coinID, covered)
            seriesCache[key] = series
            disk?.write(series, as: key)
        }
        guard let series = seriesCache[key(coinID, timeframe)] else { throw PriceServiceError.badResponse }
        return series
    }

    func savedSeries(for coinID: String, over timeframe: ChartTimeframe) -> ChartSeries? {
        let key = key(coinID, timeframe)
        if let cached = seriesCache[key] { return cached }
        guard let stored = disk?.read(ChartSeries.self, from: key), stored.points.count >= 2 else { return nil }
        seriesCache[key] = stored
        return stored
    }

    func forgetSaved() {
        quoteCache = [:]
        seriesCache = [:]
        disk?.clear()
    }

    private func key(_ coinID: String, _ timeframe: ChartTimeframe) -> String { "\(coinID)-\(timeframe.rawValue)" }
}

/// Small JSON files in the caches folder. iOS may delete them, and losing one only means another request.
private struct ChartDisk: Sendable {
    let directory: URL

    private func file(_ name: String) -> URL {
        // Coin IDs come from the network, so nothing in one may act as a path.
        directory.appending(path: name.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined() + ".json")
    }
    func read<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: file(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    func write(_ value: some Encodable, as name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: file(name), options: .atomic)
    }
    func clear() { try? FileManager.default.removeItem(at: directory) }
}

private struct MarketRow: Decodable, Sendable {
    struct Sparkline: Decodable, Sendable { var price: [Decimal?]? }
    var id: String
    var current_price: Decimal?
    var price_change_percentage_24h: Decimal?
    var high_24h: Decimal?
    var low_24h: Decimal?
    var market_cap: Decimal?
    var total_volume: Decimal?
    var sparkline_in_7d: Sparkline?

    func snapshot(at date: Date, limit: Int) -> CoinMarketSnapshot? {
        guard let current_price else { return nil }
        return CoinMarketSnapshot(coinID: id, priceUSD: current_price, change24hPercent: price_change_percentage_24h, updatedAt: date,
                                  high24h: high_24h, low24h: low_24h, marketCap: market_cap, volume24h: total_volume,
                                  sparkline: (sparkline_in_7d?.price ?? []).compactMap { $0 }.thinned(to: limit) { $0 })
    }
}

private struct MarketChart: Decodable, Sendable {
    /// Pairs of milliseconds and price.
    var prices: [[Decimal?]]

    var points: [PricePoint] {
        prices.compactMap { pair in
            guard pair.count == 2, let time = pair[0], let price = pair[1] else { return nil }
            return PricePoint(date: Date(timeIntervalSince1970: NSDecimalNumber(decimal: time / 1000).doubleValue), price: price)
        }
    }
}

// MARK: Samples

/// Invented price history for previews, tests and offline launches: the same coin always gets the same shape,
/// ending on its sample price. Always flagged as a sample.
enum SampleCharts {
    static func snapshot(_ coinID: String, price: Decimal, change: Decimal, now: Date = .now) -> CoinMarketSnapshot {
        let day = series(coinID, over: .day, price: price, change: change, now: now)
        let week = series(coinID, over: .week, price: price, change: change, now: now)
        return CoinMarketSnapshot(coinID: coinID, priceUSD: price, change24hPercent: change, updatedAt: now, isSample: true,
                                  high24h: day?.high, low24h: day?.low, marketCap: price * 19_800_000, volume24h: price * 412_000,
                                  sparkline: week?.points.map(\.price).thinned(to: 48) { $0 } ?? [])
    }

    static func series(_ coinID: String, over timeframe: ChartTimeframe, price: Decimal, change: Decimal, now: Date = .now) -> ChartSeries? {
        let count = 145, last = count - 1
        var random = SplitMix(seed: "\(coinID)\(timeframe.rawValue)")
        var walk = [0]
        for _ in 0..<last { walk.append(walk[walk.count - 1] + Int(random.next() % 201) - 100) }
        // Pulled back to zero at both ends, so the walk adds movement without moving the first and last price.
        let sway = walk.indices.map { walk[$0] * last - walk[last] * $0 }
        let widest = Decimal(max(sway.map(abs).max() ?? 1, 1))

        let isSteady = abs(price - 1) < Decimal(string: "0.02")!
        let swing = isSteady ? Decimal(string: "0.0004")! : swing(over: timeframe)
        let start: Decimal = timeframe == .day ? price / (1 + change / 100) : price * (1 + swing * (random.next() % 2 == 0 ? 1 : -1))
        let span = TimeInterval(timeframe.days(now: now)) * 86_400
        let points = walk.indices.map { index in
            let along = Decimal(index) / Decimal(last)
            let value = index == last ? price : start + (price - start) * along + price * swing * Decimal(sway[index]) / widest
            return PricePoint(date: now.addingTimeInterval(span * (Double(index) / Double(last) - 1)), price: value)
        }
        return ChartSeries(coinID: coinID, timeframe: timeframe, points: points, fetchedAt: now, isSample: true)
    }

    private static func swing(over timeframe: ChartTimeframe) -> Decimal {
        let percent = switch timeframe { case .day: 1; case .week: 4; case .month: 8; case .quarter: 14; case .halfYear: 18; case .yearToDate, .year: 24 }
        return Decimal(percent) / 100
    }

    /// Swift's own generator and hashes differ on every launch.
    private struct SplitMix {
        var state: UInt64 = 0xCBF2_9CE4_8422_2325
        init(seed: String) { for byte in seed.utf8 { state = (state ^ UInt64(byte)) &* 0x100_0000_01B3 } }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
