import Foundation
import SwiftData

/// Base currency per US dollar as fetched, kept so the last real rate survives going offline.
@Model
final class FXRateSnapshot {
    @Attribute(.unique) var id: UUID
    private(set) var rateRaw: String
    var baseCurrencyCode: String
    var source: String
    /// When the provider published the rate. Reference rates pause on weekends.
    var publishedAt: Date
    var fetchedAt: Date

    init(rate: Decimal, baseCurrencyCode: String = AppDefaults.baseCurrencyCode, source: String, publishedAt: Date, fetchedAt: Date) {
        id = UUID()
        rateRaw = DecimalStorage.encode(rate)
        self.baseCurrencyCode = baseCurrencyCode
        self.source = source
        self.publishedAt = publishedAt
        self.fetchedAt = fetchedAt
    }

    var rate: Decimal { DecimalStorage.decode(rateRaw) }
}
