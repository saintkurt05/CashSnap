import Foundation
import SwiftData
import Testing
@testable import Pitaka

/// Scripted network: records requests and answers by host.
actor StubNetwork {
    private(set) var requests: [URLRequest] = []
    private var answers: [String: (Int, String, [String: String])] = [:]
    func answer(_ host: String, _ status: Int, _ body: String = "", headers: [String: String] = [:]) { answers[host] = (status, body, headers) }
    func respond(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard let (status, body, headers) = answers[request.url!.host()!] else { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}
final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var date = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { date } }
    func advance(_ s: TimeInterval) { lock.withLock { date += s } }
}

@Suite struct PriceServiceTests {
    let network = StubNetwork(), clock = Clock()
    var service: LiveCryptoPriceService {
        let network = network, clock = clock
        return LiveCryptoPriceService(apiKey: "k", baseCurrencyCode: "PHP", transport: { try await network.respond($0) }, now: { clock.now })
    }
    let coins = #"[{"id":"bitcoin","current_price":49199.12345678,"price_change_percentage_24h":-1.5},{"id":"dead","current_price":null}]"#

    @Test func decodesExactlyAndCachesForAMinute() async throws {
        await network.answer("api.coingecko.com", 200, coins)
        let s = service
        let quotes = try await s.quotes(for: ["bitcoin"])
        #expect(quotes.count == 1 && quotes[0].priceUSD == d("49199.12345678") && quotes[0].change24hPercent == d("-1.5"))
        _ = try await s.quotes(for: ["bitcoin"])
        #expect(await network.requests.count == 1)
        #expect(await network.requests[0].value(forHTTPHeaderField: "x-cg-demo-api-key") == "k")
        clock.advance(61)
        _ = try await s.quotes(for: ["bitcoin"])
        #expect(await network.requests.count == 2)
    }

    @Test func aCoinWithoutAPriceDoesNotDefeatTheCache() async throws {
        await network.answer("api.coingecko.com", 200, coins)
        let s = service
        for _ in 1...2 { #expect(try await s.quotes(for: ["bitcoin", "dead", "unknown"]).map(\.coinID) == ["bitcoin"]) }
        #expect(await network.requests.count == 1)
    }

    @Test func rateIsReusedForAnHour() async throws {
        await network.answer("api.frankfurter.dev", 200, #"{"date":"2026-12-24","rates":{"PHP":64.105}}"#)
        let s = service
        #expect(try await s.usdRate().rate == d("64.105"))
        clock.advance(3599)
        _ = try await s.usdRate()
        #expect(await network.requests.count == 1)
        clock.advance(2)
        _ = try await s.usdRate()
        #expect(await network.requests.count == 2)
    }

    @Test func rateLimitStopsRequestsUntilRetryTime() async throws {
        await network.answer("api.coingecko.com", 429, headers: ["Retry-After": "90"])
        let s = service, until = clock.now + 90
        await #expect(throws: PriceServiceError.rateLimited(until: until)) { try await s.quotes(for: ["bitcoin"]) }
        await #expect(throws: PriceServiceError.rateLimited(until: until)) { try await s.quotes(for: ["bitcoin"]) }
        #expect(await network.requests.count == 1)
        clock.advance(91)
        await network.answer("api.coingecko.com", 200, coins)
        #expect(try await s.quotes(for: ["bitcoin"]).count == 1)
    }

    @Test func rateFallsBackToTheSecondProvider() async throws {
        await network.answer("open.er-api.com", 200, #"{"time_last_update_unix":1799990000,"rates":{"PHP":64.072531}}"#)
        let backup = try await service.usdRate()
        #expect(backup.rate == d("64.072531") && backup.source == "ExchangeRate-API")
        await network.answer("api.frankfurter.dev", 200, #"{"date":"2026-12-24","rates":{"PHP":64.105}}"#)
        #expect(try await service.usdRate().source == "Frankfurter")
    }

    @Test func dollarBaseNeedsNoRateRequest() async throws {
        let network = network
        let service = LiveCryptoPriceService(baseCurrencyCode: "USD", transport: { try await network.respond($0) })
        let first = try await service.usdRate()
        #expect(first.rate == 1)
        // The same publish date each time, so saved rates don't pile up.
        #expect(try await service.usdRate().publishedAt == first.publishedAt)
        #expect(await network.requests.isEmpty)
    }

    @Test @MainActor func offlineKeepsRealPricesAndLabelsSamples() async throws {
        let f = try Fixture()
        let btc = try f.asset("bitcoin")
        btc.currentPriceUSD = 12345
        let store = MarketStore(service: MockCryptoPriceService(failingWith: .offline))
        await store.refresh(in: f.context)
        #expect(btc.currentPriceUSD == 12345 && !btc.isSamplePrice)
        let eth = try f.asset("ethereum")
        #expect(eth.hasPrice && eth.isSamplePrice)
        #expect(store.fx?.isSample == true)
        #expect(store.failureMessage == "You’re offline.")
        #expect(try f.context.fetchCount(FetchDescriptor<FXRateSnapshot>()) == 0)
    }

    @Test(.enabled(if: AppDefaults.cryptoEnabled)) @MainActor func coinAddedDuringARefreshStillGetsAPrice() async throws {
        let f = try Fixture()
        let store = MarketStore(service: SlowPrices())
        let first = Task { @MainActor in await store.refresh(in: f.context) }
        while !store.isLoading { await Task.yield() }
        let xrp = try f.ledger.watch(coinID: "ripple", symbol: "XRP", name: "XRP")
        await store.refresh(in: f.context)
        await first.value
        #expect(xrp.hasPrice && store.phase == .ready)
    }
}

private struct SlowPrices: CryptoPriceService {
    let base = MockCryptoPriceService()
    func quotes(for ids: [String]) async throws -> [CoinMarketSnapshot] {
        try await Task.sleep(for: .milliseconds(50))
        return try await base.quotes(for: ids)
    }
    func usdRate() async throws -> FXQuote { try await base.usdRate() }
    func search(_ query: String) async throws -> [CoinSummary] { try await base.search(query) }
    func series(for id: String, over timeframe: ChartTimeframe) async throws -> ChartSeries { try await base.series(for: id, over: timeframe) }
    func savedSeries(for id: String, over timeframe: ChartTimeframe) async -> ChartSeries? { nil }
    func savedQuotes() async -> [CoinMarketSnapshot] { [] }
    func forgetSaved() async {}
}
