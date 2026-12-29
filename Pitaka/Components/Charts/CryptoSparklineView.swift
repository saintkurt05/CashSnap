import Charts
import SwiftUI

extension Decimal {
    /// For chart coordinates only. Never do money math with this.
    var plotted: Double { NSDecimalNumber(decimal: self).doubleValue }
}

/// Seven days of prices as a small line: green if the week ended higher or level, red if lower. The dashed line is where it began.
struct CryptoSparklineView: View {
    /// Oldest first.
    let prices: [Decimal]
    static let size = CGSize(width: 64, height: 28)

    var body: some View {
        Group {
            if let first = prices.first, let last = prices.last, prices.count >= 2 { chart(first, tint: last >= first ? AppTheme.gain : AppTheme.loss) }
            // The space stays, so rows line up while prices load.
            else { Color.clear }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    private func chart(_ open: Decimal, tint: Color) -> some View {
        let domain = domain(around: open)
        return Chart {
            ForEach(Array(prices.enumerated()), id: \.offset) { index, price in
                AreaMark(x: .value("Hour", index), yStart: .value("Low", domain.lowerBound), yEnd: .value("Price", price.plotted))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Hour", index), y: .value("Price", price.plotted))
                    .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            RuleMark(y: .value("Start", open.plotted)).foregroundStyle(AppTheme.muted.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
        }
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .chartXScale(domain: 0...(prices.count - 1)).chartYScale(domain: domain)
    }

    /// At least 1% tall. Otherwise a stablecoin's tiny wobble would look like a crash.
    private func domain(around open: Decimal) -> ClosedRange<Double> {
        let low = prices.min() ?? open, high = prices.max() ?? open
        let half = max(high - low, open / 100) / 2 * Decimal(108) / 100, middle = (high + low) / 2
        return (middle - half).plotted...(middle + half).plotted
    }
}

#Preview("Up, down, steady, waiting") {
    VStack(spacing: Space.xl) {
        CryptoSparklineView(prices: [1, 3, 2, 5, 4, 6].map { 100 + $0 })
        CryptoSparklineView(prices: [6, 4, 5, 2, 3, 1].map { 100 + $0 })
        CryptoSparklineView(prices: ["0.9996", "0.9999", "0.9995", "0.9998"].map { Decimal(string: $0)! })
        CryptoSparklineView(prices: [])
    }
    .padding().background(AppTheme.surface)
}
