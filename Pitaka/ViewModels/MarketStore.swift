import Foundation
import Observation
import SwiftData

/// Owns price freshness for the whole app. Real prices are saved, so going offline shows the
/// last real numbers with their age instead of invented ones.
@MainActor
@Observable
final class MarketStore {
    enum Phase: Equatable { case idle, loading, ready, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var fx: FXQuote?
    private(set) var lastSuccess: Date?
    /// Day range, market size and the week's prices, by coin ID. The price itself is saved on the coin.
    private(set) var snapshots: [String: CoinMarketSnapshot] = [:]

    private var needsAnotherPass = false
    private let service: any CryptoPriceService
    private let fallback = MockCryptoPriceService()

    init(service: any CryptoPriceService) { self.service = service }

    /// Base currency per US dollar.
    var usdRate: Decimal? { fx?.rate }
    /// Only a rate that was really published. Use this for anything written to the ledger.
    var liveRate: Decimal? { fx?.publishedRate }
    var isLoading: Bool { phase == .loading }
    var failureMessage: String? { if case let .failed(message) = phase { message } else { nil } }

    func loadSavedRate(from context: ModelContext) {
        let code = AppDefaults.baseCurrencyCode
        var descriptor = FetchDescriptor<FXRateSnapshot>(predicate: #Predicate { $0.baseCurrencyCode == code }, sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        guard fx == nil, let saved = try? context.fetch(descriptor).first else { return }
        fx = FXQuote(rate: saved.rate, source: saved.source, publishedAt: saved.publishedAt, fetchedAt: saved.fetchedAt)
    }

    func refreshIfStale(in context: ModelContext, after interval: TimeInterval = 300) async {
        if let lastSuccess, Date.now.timeIntervalSince(lastSuccess) < interval { return }
        await refresh(in: context)
    }

    /// A call made mid-refresh queues one more pass, so a coin added meanwhile still gets a price.
    func refresh(in context: ModelContext) async {
        guard phase != .loading else { needsAnotherPass = true; return }
        repeat {
            needsAnotherPass = false
            await fetchAndApply(in: context)
        } while needsAnotherPass && failureMessage == nil && !Task.isCancelled
    }

    private func fetchAndApply(in context: ModelContext) async {
        loadSavedRate(from: context)
        phase = .loading
        if snapshots.isEmpty { snapshots = await Dictionary(service.savedQuotes().map { ($0.coinID, $0) }) { first, _ in first } }
        let ids = AppDefaults.cryptoEnabled ? ((try? context.fetch(FetchDescriptor<AssetHolding>())) ?? []).map(\.coinID) : []

        let service = service
        async let quotesResult = Self.capture { try await service.quotes(for: ids) }
        async let rateResult = Self.capture { try await service.usdRate() }
        let (quotes, rate) = await (quotesResult, rateResult)

        var failures: [any Error] = []
        switch quotes {
        case let .success(values): apply(values, in: context)
        case let .failure(error):
            failures.append(error)
            await fillMissingPrices(in: context)
        }
        switch rate {
        case let .success(value): fx = value; saveSnapshot(value, in: context)
        case let .failure(error):
            failures.append(error)
            if fx == nil { fx = try? await fallback.usdRate() }
        }
        try? context.save()

        if let error = failures.first {
            // Leaving the screen cancels a refresh. That is not a failure worth showing.
            phase = error is CancellationError ? .idle : .failed(error.localizedDescription)
        } else {
            lastSuccess = .now
            phase = .ready
        }
    }

    func search(_ query: String) async throws -> [CoinSummary] { try await service.search(query) }

    // MARK: Charts

    /// What this iPhone already has, however old.
    func savedSeries(for asset: AssetHolding, over timeframe: ChartTimeframe) async -> ChartSeries? { await service.savedSeries(for: asset.coinID, over: timeframe) }

    /// A coin that only ever had a sample price gets a sample chart to match. Any other failure is reported.
    func series(for asset: AssetHolding, over timeframe: ChartTimeframe) async throws -> ChartSeries {
        let id = asset.coinID, isSample = asset.isSamplePrice
        do { return try await service.series(for: id, over: timeframe) } catch {
            if isSample, !(error is CancellationError), let sample = try? await fallback.series(for: id, over: timeframe) { return sample }
            throw error
        }
    }

    func forgetCharts() async {
        snapshots = [:]
        await service.forgetSaved()
    }

    // MARK: Applying results

    private func apply(_ quotes: [CoinMarketSnapshot], in context: ModelContext, onlyMissing: Bool = false) {
        let assets = (try? context.fetch(FetchDescriptor<AssetHolding>())) ?? []
        let byID = Dictionary(quotes.map { ($0.coinID, $0) }, uniquingKeysWith: { first, _ in first })
        for asset in assets {
            guard let quote = byID[asset.coinID], !onlyMissing || needsSample(asset) else { continue }
            snapshots[asset.coinID] = quote
            asset.currentPriceUSD = quote.priceUSD
            asset.change24hPercent = quote.change24hPercent
            asset.priceUpdatedAt = quote.updatedAt
            asset.isSamplePrice = quote.isSample
        }
    }

    private func needsSample(_ asset: AssetHolding) -> Bool { !asset.hasPrice || asset.isSamplePrice }

    private func fillMissingPrices(in context: ModelContext) async {
        let ids = ((try? context.fetch(FetchDescriptor<AssetHolding>())) ?? []).filter(needsSample).map(\.coinID)
        guard !ids.isEmpty, let samples = try? await fallback.quotes(for: ids) else { return }
        apply(samples, in: context, onlyMissing: true)
    }

    /// One row per published rate; later fetches of the same rate just refresh its timestamp.
    private func saveSnapshot(_ quote: FXQuote, in context: ModelContext) {
        guard !quote.isSample else { return }
        let all = (try? context.fetch(FetchDescriptor<FXRateSnapshot>())) ?? []
        if let same = all.first(where: { $0.source == quote.source && $0.publishedAt == quote.publishedAt && $0.rate == quote.rate }) {
            same.fetchedAt = quote.fetchedAt
        } else {
            context.insert(FXRateSnapshot(rate: quote.rate, source: quote.source, publishedAt: quote.publishedAt, fetchedAt: quote.fetchedAt))
        }
    }

    private nonisolated static func capture<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }
}
