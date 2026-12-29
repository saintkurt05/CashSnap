import Foundation
import Testing
@testable import Pitaka

@Suite struct CryptoChartTests {
    let network = StubNetwork(), clock = Clock()
    let host = "api.coingecko.com"
    func service(in directory: URL? = nil) -> LiveCryptoPriceService {
        let network = network, clock = clock
        return LiveCryptoPriceService(baseCurrencyCode: "PHP", cacheDirectory: directory, transport: { try await network.respond($0) }, now: { clock.now })
    }
    func temporaryFolder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString) }
    var manila: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Manila")!; return c }
    func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    func point(_ seconds: TimeInterval, _ price: String) -> PricePoint { PricePoint(date: Date(timeIntervalSince1970: seconds), price: d(price)) }
    func query(_ name: String, of request: URLRequest?) -> String? {
        URLComponents(url: request!.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == name }?.value
    }

    // MARK: Timeframes

    @Test func timeframesAskForDays() {
        let fixed: [ChartTimeframe: Int] = [.day: 1, .week: 7, .month: 30, .quarter: 90, .halfYear: 180, .year: 365]
        for (timeframe, days) in fixed { #expect(timeframe.days() == days) }
    }

    @Test(arguments: [("2026-01-01T00:00:00+08:00", 1), ("2026-01-01T09:00:00+08:00", 1), ("2026-01-02T00:00:01+08:00", 2),
                      ("2026-03-01T12:00:00+08:00", 60), ("2028-12-31T23:00:00+08:00", 365)])
    func yearToDateCountsFromJanuaryFirst(now: String, days: Int) {
        // The last one is a leap year's 366th day, more than CoinGecko serves for free.
        #expect(ChartTimeframe.yearToDate.days(now: date(now), calendar: manila) == days)
    }

    @Test func yearToDateDropsLastYear() {
        let now = date("2026-01-03T12:00:00+08:00")
        let points = ["2025-12-31T23:00:00+08:00", "2026-01-01T00:00:00+08:00", "2026-01-02T00:00:00+08:00"].map { PricePoint(date: date($0), price: 1) }
        #expect(ChartTimeframe.yearToDate.trim(points, now: now, calendar: manila) == Array(points.dropFirst()))
        #expect(ChartTimeframe.year.trim(points, now: now, calendar: manila) == points)
        // Minutes into the year there is still a line to draw.
        #expect(ChartTimeframe.yearToDate.trim(points, now: date("2026-01-01T00:01:00+08:00"), calendar: manila).count == 2)
        #expect(ChartTimeframe.yearToDate.trim(Array(points.prefix(2)), now: now, calendar: manila).count == 2)
    }

    // MARK: Math

    @Test func changeBetweenTwoPoints() throws {
        let series = try #require(ChartSeries(coinID: "x", timeframe: .week, points: [point(0, "100"), point(10, "80"), point(20, "120")], fetchedAt: .now))
        #expect(series.change.amount == 20 && series.change.percent == 20)
        #expect(series.delta(from: 1, to: 2).amount == 40 && series.delta(from: 1, to: 2).percent == 50)
        #expect(series.delta(from: 0, to: 1).percent == -20)
        #expect(series.high == 120 && series.low == 80 && series.open == 100)
        #expect(PriceDelta(from: 0, to: 5).percent == nil)
        #expect(PriceDelta(price: 110, percent: 10)?.amount == 10)
        #expect(PriceDelta(price: 110, percent: nil) == nil && PriceDelta(price: 0, percent: -100) == nil)
        #expect(ChartSeries(coinID: "x", timeframe: .week, points: [point(0, "1")], fetchedAt: .now) == nil)
    }

    @Test func convertsWithoutRounding() {
        #expect(PriceDisplay(rate: d("64.105")).convert(d("49199.12345678")) == d("3153909.8091968819"))
        #expect(PriceDisplay.dollars.convert(d("0.1")) == d("0.1") && PriceDisplay.dollars.code == "USD")
        #expect(PriceDisplay(prefersBase: true, usdRate: nil).rate == nil)
        #expect(PriceDisplay(prefersBase: false, usdRate: 64).rate == nil)
        #expect(PriceDisplay.dollars.digits(forSpan: 900) == 2 && PriceDisplay.dollars.digits(forSpan: 0) == 2)
        #expect(PriceDisplay.dollars.digits(forSpan: d("0.0004")) == 5)
    }

    @Test func fingerSnapsToTheClosestPoint() throws {
        let series = try #require(ChartSeries(coinID: "x", timeframe: .day, points: [point(0, "1"), point(10, "2"), point(30, "3")], fetchedAt: .now))
        for (second, index) in [(-50, 0), (0, 0), (4, 0), (6, 1), (19, 1), (21, 2), (99, 2)] {
            #expect(series.nearestIndex(to: Date(timeIntervalSince1970: TimeInterval(second))) == index)
        }
    }

    @Test func thinningKeepsEndsPeaksAndOrder() {
        var points = (0..<2161).map { point(TimeInterval($0), String(1000 + $0 % 7)) }
        points[700].price = 5000
        points[1500].price = 1
        let thin = points.thinned(to: 160, by: \.price)
        #expect(thin.count <= 160 && thin.count > 100)
        #expect(thin.first == points.first && thin.last == points.last)
        #expect(thin.contains(points[700]) && thin.contains(points[1500]))
        #expect(thin.map(\.date) == thin.map(\.date).sorted())
        #expect(Array(points.prefix(100)).thinned(to: 160, by: \.price).count == 100)
    }

    // MARK: Badges

    @Test func badgeCyclesAndFallsBackForWatchedCoins() {
        #expect(CoinBadge.allCases.map(\.next) == [.change, .value, .profit, .percent])
        func badge(_ badge: CoinBadge, owned: Bool = true) -> CoinBadgeContent {
            CoinBadgeContent(badge, priceUSD: 110, percent: 10, valueUSD: 220, profitUSD: -5, isOwned: owned, prices: .dollars, usdRate: 64)
        }
        #expect(badge(.percent).text == "+10.00%" && !badge(.percent).isPersonal)
        #expect(badge(.change).direction == 10 && !badge(.change).isPersonal)
        #expect(badge(.value).isPersonal && badge(.value).direction == nil)
        #expect(badge(.profit).isPersonal && badge(.profit).direction == -5)
        // Nothing personal about a coin you only watch.
        for mode in [CoinBadge.value, .profit] { #expect(badge(mode, owned: false) == badge(.percent, owned: false)) }
    }

    // MARK: Requests and cache

    @Test func oneRequestBringsPricesStatsAndSparklines() async throws {
        await network.answer(host, 200, #"[{"id":"bitcoin","current_price":50120,"price_change_percentage_24h":0.9,"high_24h":50183,"low_24h":49011.5,"market_cap":1008629640993,"total_volume":15449928429,"sparkline_in_7d":{"price":[46692.14488634654,null,49877.33958972094]}},{"id":"tether","current_price":0.9995}]"#)
        let quotes = try await service().quotes(for: ["tether", "bitcoin"])
        let requests = await network.requests
        #expect(requests.count == 1 && query("sparkline", of: requests.first) == "true" && query("ids", of: requests.first) == "bitcoin,tether")
        #expect(quotes[0].low24h == d("49011.5") && quotes[0].marketCap == d("1008629640993") && quotes[0].volume24h == d("15449928429"))
        #expect(quotes[0].sparkline == [d("46692.14488634654"), d("49877.33958972094")])
        #expect(quotes[1].sparkline.isEmpty && quotes[1].high24h == nil)
    }

    @Test(arguments: [(ChartTimeframe.day, 120.0), (.week, 600), (.month, 600), (.quarter, 3600), (.yearToDate, 3600), (.year, 3600)])
    func chartsAreReusedUntilTheyExpire(timeframe: ChartTimeframe, lifetime: TimeInterval) async throws {
        await network.answer(host, 200, #"{"prices":[[1799000000000,1.5],[1799900000000,null],[1799990000000,2.25]]}"#)
        let s = service()
        let series = try await s.series(for: "bitcoin", over: timeframe)
        #expect(series.points.map(\.price) == [d("1.5"), d("2.25")] && !series.isSample)
        clock.advance(lifetime - 1)
        _ = try await s.series(for: "bitcoin", over: timeframe)
        #expect(await network.requests.count == 1)
        clock.advance(2)
        _ = try await s.series(for: "bitcoin", over: timeframe)
        #expect(await network.requests.count == 2)
        #expect(Int(query("days", of: await network.requests.first)!) == timeframe.requestDays(now: clock.now))
    }

    @Test func oneReplyFillsEveryChartItCovers() async throws {
        let now = clock.now, hours = (0...(90 * 24)).map { "[\(Int(now.timeIntervalSince1970) - $0 * 3600)000,\(5000 - $0)]" }.reversed()
        await network.answer(host, 200, "{\"prices\":[\(hours.joined(separator: ","))]}")
        let s = service()
        let quarter = try await s.series(for: "bitcoin", over: .quarter)
        let month = try await s.series(for: "bitcoin", over: .month), week = try await s.series(for: "bitcoin", over: .week)
        #expect(await network.requests.count == 1)
        #expect(quarter.open == 5000 - 90 * 24 && month.open == 5000 - 30 * 24 && week.open == 5000 - 7 * 24)
        #expect([quarter, month, week].allSatisfy { $0.points.last?.price == 5000 && $0.points.count <= CryptoChartService.pointLimit })
        // 5-minute and daily points come from their own replies.
        _ = try await s.series(for: "bitcoin", over: .day)
        _ = try await s.series(for: "bitcoin", over: .year)
        _ = try await s.series(for: "bitcoin", over: .halfYear)
        #expect(await network.requests.count == 3)
    }

    @Test @MainActor func aFailedTimeframeDoesNotKeepTheOldLine() async throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), model = CryptoChartModel()
        btc.currentPriceUSD = 12345
        await model.load(btc, from: MarketStore(service: MockCryptoPriceService()))
        #expect(model.series != nil)
        model.timeframe = .year
        await model.load(btc, from: MarketStore(service: MockCryptoPriceService(failingWith: .offline)))
        #expect(model.series == nil && model.errorMessage != nil && !model.isLoading)
    }

    @Test func chartsSurviveARelaunchAndCanBeForgotten() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        await network.answer(host, 200, #"{"prices":[[1799000000000,49199.123456789012],[1799990000000,0.00000812]]}"#)
        let first = try await service(in: folder).series(for: "bitcoin", over: .month)
        let relaunched = service(in: folder)
        #expect(try await relaunched.series(for: "bitcoin", over: .month) == first)
        #expect(first.points.map(\.price) == [d("49199.123456789012"), d("0.00000812")])
        #expect(await network.requests.count == 1)
        // Out of date and offline: the old chart is still there to show, with its real age.
        clock.advance(5000)
        await network.answer(host, 500)
        await #expect(throws: PriceServiceError.badResponse) { try await relaunched.series(for: "bitcoin", over: .month) }
        #expect(await relaunched.savedSeries(for: "bitcoin", over: .month) == first)
        await relaunched.forgetSaved()
        #expect(await service(in: folder).savedSeries(for: "bitcoin", over: .month) == nil)
    }

    @Test func aRateLimitOnChartsAlsoPausesPrices() async throws {
        await network.answer(host, 429, headers: ["Retry-After": "90"])
        let s = service(), limit = PriceServiceError.rateLimited(until: clock.now + 90)
        await #expect(throws: limit) { try await s.series(for: "bitcoin", over: .day) }
        await #expect(throws: limit) { try await s.quotes(for: ["bitcoin"]) }
        await #expect(throws: limit) { try await s.search("bit") }
        #expect(await network.requests.count == 1)
    }

    // MARK: Samples

    @Test(arguments: ChartTimeframe.allCases) func samplesAreRepeatableAndLabeled(timeframe: ChartTimeframe) throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let make = { SampleCharts.series("bitcoin", over: timeframe, price: 49199, change: d("0.30"), now: now) }
        let series = try #require(make())
        #expect(series == make() && series.isSample)
        #expect(series.points.last?.price == 49199 && series.points.last?.date == now && series.low > 0)
        #expect(series.points.count <= CryptoChartService.pointLimit)
        if timeframe == .day { #expect(abs((series.change.percent ?? 0) - d("0.30")) < d("0.0001")) }
    }

    @Test @MainActor func selectionFollowsFingersAndClears() async throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), market = MarketStore(service: MockCryptoPriceService()), model = CryptoChartModel()
        await model.load(btc, from: market)
        let points = try #require(model.series?.points)
        model.select([points[20].date])
        #expect(model.selection == .point(20))
        model.select([points[90].date, points[30].date])
        #expect(model.selection == .span(30, 90))
        model.select([])
        #expect(model.selection == nil)
        // Fingers on the old chart mean nothing while the next one loads.
        model.timeframe = .day
        model.select([points[20].date])
        #expect(model.selection == nil)
        await model.load(btc, from: market)
        #expect(model.isShowingTimeframe && !model.isLoading)
    }

    @Test @MainActor func offlineSaysSoUnlessThePriceIsASampleToo() async throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin"), market = MarketStore(service: MockCryptoPriceService(failingWith: .offline))
        btc.currentPriceUSD = 12345
        await #expect(throws: PriceServiceError.offline) { try await market.series(for: btc, over: .week) }
        btc.isSamplePrice = true
        #expect(try await market.series(for: btc, over: .week).isSample)
    }
}
