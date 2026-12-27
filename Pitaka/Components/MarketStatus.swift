import SwiftUI

/// The exchange rate behind every conversion, with its source, age and any fetch problem.
struct MarketStatus: View {
    @Environment(MarketStore.self) private var market

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let fx = market.fx {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    Text("\(Format.usd(1)) = \(Format.symbol)\(Format.rate(fx.rate)). \(fx.isSample ? "Sample rate, not live" : "\(fx.source), updated \(Format.age(fx.fetchedAt, now: timeline.date))").")
                        .foregroundStyle(fx.isSample ? AppTheme.caution : AppTheme.muted)
                }
            } else {
                Text(market.isLoading ? "Getting the exchange rate" : "No exchange rate yet. Pull down to try again.").foregroundStyle(AppTheme.muted)
            }
            if let message = market.failureMessage {
                Label("\(message) Pull down to try again.", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
            }
        }
        .font(.footnote).monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}
