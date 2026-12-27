import Foundation

struct CoinQuote: Sendable, Equatable {
    var coinID: String
    var priceUSD: Decimal
    var change24hPercent: Decimal?
    var updatedAt: Date
    var isSample = false
}

struct FXQuote: Sendable, Equatable {
    var rate: Decimal
    var source: String
    var publishedAt: Date
    var fetchedAt: Date
    var isSample = false

    /// Nil for a sample. Only a published rate may be written to the ledger.
    var publishedRate: Decimal? { isSample ? nil : rate }
}

struct CoinSummary: Sendable, Equatable, Identifiable {
    var id: String
    var symbol: String
    var name: String
    var marketCapRank: Int?
}

enum PriceServiceError: LocalizedError, Equatable {
    case rateLimited(until: Date)
    case offline
    case badResponse

    var errorDescription: String? {
        switch self {
        case let .rateLimited(until): "CoinGecko’s request limit was reached. Try again after \(until.formatted(date: .omitted, time: .shortened))."
        case .offline: "You’re offline."
        case .badResponse: "The price provider didn’t answer properly."
        }
    }
}
