import Foundation

/// How far back a price chart goes.
enum ChartTimeframe: String, CaseIterable, Identifiable, Codable, Sendable {
    case day = "1D", week = "1W", month = "1M", quarter = "3M", halfYear = "6M", yearToDate = "YTD", year = "1Y"

    var id: String { rawValue }
    var periodName: String {
        switch self {
        case .day: "Past day"
        case .week: "Past week"
        case .month: "Past month"
        case .quarter: "Past 3 months"
        case .halfYear: "Past 6 months"
        case .yearToDate: "Year to date"
        case .year: "Past year"
        }
    }

    /// CoinGecko takes a number of days, never "ytd", and serves at most 365 without a paid plan.
    func days(now: Date = .now, calendar: Calendar = .current) -> Int {
        switch self {
        case .day: 1
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .halfYear: 180
        case .year: 365
        case .yearToDate: min(max(Int((now.timeIntervalSince(startOfYear(now, calendar)) / 86_400).rounded(.up)), 1), 365)
        }
    }

    /// How many days to ask for. CoinGecko spaces points 5 minutes apart for 1 day, hourly up to 90 days and daily
    /// beyond, so the longest request of each kind also holds the shorter charts, just as detailed.
    func requestDays(now: Date = .now, calendar: Calendar = .current) -> Int {
        guard self != .day else { return 1 }
        return days(now: now, calendar: calendar) <= 90 ? 90 : 365
    }

    /// The part of a longer history that belongs to this timeframe.
    func trim(_ points: [PricePoint], now: Date = .now, calendar: Calendar = .current) -> [PricePoint] {
        let start = self == .yearToDate ? startOfYear(now, calendar) : now.addingTimeInterval(-86_400 * TimeInterval(days(now: now, calendar: calendar)))
        let kept = points.filter { $0.date >= start }
        return kept.count >= 2 ? kept : points.suffix(2)
    }

    private func startOfYear(_ now: Date, _ calendar: Calendar) -> Date { calendar.dateInterval(of: .year, for: now)?.start ?? now }

    /// How long a fetched chart counts as current.
    var lifetime: TimeInterval {
        switch self {
        case .day: 2 * 60
        case .week, .month: 10 * 60
        case .quarter, .halfYear, .yearToDate, .year: 60 * 60
        }
    }
}

struct PricePoint: Codable, Equatable, Sendable {
    var date: Date
    /// US dollars.
    var price: Decimal
}

/// The change between two prices.
struct PriceDelta: Equatable, Sendable {
    let amount: Decimal
    /// Nil when the first price is zero.
    let percent: Decimal?

    init(from start: Decimal, to end: Decimal) {
        amount = end - start
        percent = start > 0 ? amount / start * 100 : nil
    }

    /// The move behind a "24h %" figure. Nil when there is no figure, or no price it could have come from.
    init?(price: Decimal, percent: Decimal?) {
        guard let percent, percent > -100 else { return nil }
        self.init(from: price / (1 + percent / 100), to: price)
    }
}

/// Everything the coin list shows about one coin, from a single request.
struct CoinMarketSnapshot: Codable, Equatable, Sendable {
    var coinID: String
    var priceUSD: Decimal
    var change24hPercent: Decimal?
    var updatedAt: Date
    var isSample = false
    var high24h: Decimal?
    var low24h: Decimal?
    var marketCap: Decimal?
    var volume24h: Decimal?
    /// Seven days, oldest first.
    var sparkline: [Decimal] = []
}

/// One coin over one timeframe, oldest first, in US dollars. Never empty.
struct ChartSeries: Codable, Equatable, Sendable {
    let coinID: String
    let timeframe: ChartTimeframe
    let points: [PricePoint]
    let fetchedAt: Date
    let isSample: Bool

    init?(coinID: String, timeframe: ChartTimeframe, points: [PricePoint], fetchedAt: Date, isSample: Bool = false) {
        guard points.count >= 2 else { return nil }
        self.coinID = coinID
        self.timeframe = timeframe
        self.points = points
        self.fetchedAt = fetchedAt
        self.isSample = isSample
    }

    var open: Decimal { points[0].price }
    var low: Decimal { points.reduce(open) { min($0, $1.price) } }
    var high: Decimal { points.reduce(open) { max($0, $1.price) } }
    var change: PriceDelta { delta(from: 0, to: points.count - 1) }

    func delta(from first: Int, to last: Int) -> PriceDelta { PriceDelta(from: points[first].price, to: points[last].price) }

    func isCurrent(at now: Date) -> Bool { now.timeIntervalSince(fetchedAt) < timeframe.lifetime }

    /// The point closest in time. Dates outside the chart give its first or last point.
    func nearestIndex(to date: Date) -> Int {
        var low = 0, high = points.count - 1
        while low < high {
            let middle = (low + high) / 2
            if points[middle].date < date { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return 0 }
        return date.timeIntervalSince(points[low - 1].date) < points[low].date.timeIntervalSince(date) ? low - 1 : low
    }
}

extension Array {
    /// At most `limit` elements: the first, the last, and the lowest and highest of each stretch between them,
    /// so a thinned chart still shows every peak and dip.
    func thinned(to limit: Int, by value: (Element) -> Decimal) -> [Element] {
        guard count > limit, limit >= 4 else { return self }
        let inner = count - 2, stretches = (limit - 2) / 2
        var kept = [self[0]]
        for stretch in 0..<stretches {
            let range = (1 + stretch * inner / stretches)..<(1 + (stretch + 1) * inner / stretches)
            guard let low = range.min(by: { value(self[$0]) < value(self[$1]) }), let high = range.max(by: { value(self[$0]) < value(self[$1]) }) else { continue }
            kept.append(self[Swift.min(low, high)])
            if low != high { kept.append(self[Swift.max(low, high)]) }
        }
        kept.append(self[count - 1])
        return kept
    }
}

/// Shows dollar prices in dollars, or converted at one exchange rate.
struct PriceDisplay: Equatable, Sendable {
    /// Base currency per dollar. Nil shows dollars.
    let rate: Decimal?

    static let storageKey = "showsCoinsInBaseCurrency"
    static let isOffered = AppDefaults.baseCurrencyCode != "USD"

    static let dollars = PriceDisplay(rate: nil)
    init(rate: Decimal?) { self.rate = rate }
    /// Falls back to dollars while no exchange rate is known.
    init(prefersBase: Bool, usdRate: Decimal?) { rate = prefersBase && Self.isOffered ? usdRate : nil }

    var code: String { rate == nil ? "USD" : AppDefaults.baseCurrencyCode }
    func convert(_ usd: Decimal) -> Decimal { usd * (rate ?? 1) }

    func price(_ usd: Decimal, digits: Int? = nil) -> String { Format.price(convert(usd), code: code, digits: digits) }
    func signed(_ usd: Decimal, digits: Int? = nil) -> String { Format.price(convert(usd), code: code, digits: digits, isSigned: true) }
    func compact(_ usd: Decimal) -> String { Format.compact(convert(usd), code: code) }

    /// Decimals needed to tell prices apart across a dollar span: two for Bitcoin, more for a stablecoin.
    func digits(forSpan usd: Decimal) -> Int {
        var span = abs(convert(usd)) * 100, digits = 2
        guard span > 0 else { return digits }
        while span < 10, digits < 8 { span *= 10; digits += 1 }
        return digits
    }
}
