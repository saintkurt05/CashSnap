import Foundation

/// The network, or a stand-in for tests. Turns connection problems into errors the app can explain.
struct PriceTransport: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let request: Send
    init(_ request: @escaping Send) { self.request = request }

    static func live() -> PriceTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        return PriceTransport { try await session.data(for: $0) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await self.request(request)
            guard let http = response as? HTTPURLResponse else { throw PriceServiceError.badResponse }
            return (data, http)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw PriceServiceError.offline
        }
    }
}

/// Every CoinGecko request goes through one of these, so prices, charts and search share a single back-off.
actor CoinGeckoClient {
    private let apiKey: String?
    private let transport: PriceTransport
    private let now: @Sendable () -> Date
    private var blockedUntil: Date?
    private var consecutiveLimits = 0

    init(apiKey: String?, transport: PriceTransport, now: @escaping @Sendable () -> Date) {
        self.apiKey = apiKey
        self.transport = transport
        self.now = now
    }

    func get<T: Decodable & Sendable>(_ type: T.Type, _ path: String, query: [String: String]) async throws -> T {
        if let blockedUntil, blockedUntil > now() { throw PriceServiceError.rateLimited(until: blockedUntil) }
        var components = URLComponents(string: "https://api.coingecko.com/api/v3/\(path)")!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "x-cg-demo-api-key") }

        let (data, response) = try await transport.send(request)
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
        do { return try JSONDecoder().decode(type, from: data) } catch { throw PriceServiceError.badResponse }
    }
}
