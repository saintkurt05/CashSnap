import Foundation
import Observation

/// The chart on screen and what the fingers on it have picked.
@MainActor
@Observable
final class CryptoChartModel {
    /// Positions in the chart's points.
    enum Selection: Equatable {
        case point(Int)
        case span(Int, Int)
    }

    var timeframe = ChartTimeframe.week
    /// The last chart that loaded. While another timeframe loads, this one stays, dimmed.
    private(set) var series: ChartSeries?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var selection: Selection?

    var isShowingTimeframe: Bool { series?.timeframe == timeframe }

    /// Shows what's saved at once, then replaces it if it's out of date.
    func load(_ asset: AssetHolding, from market: MarketStore) async {
        let wanted = timeframe
        selection = nil
        errorMessage = nil
        isLoading = true
        if let saved = await market.savedSeries(for: asset, over: wanted), !Task.isCancelled { series = saved }
        do {
            let loaded = try await market.series(for: asset, over: wanted)
            guard !Task.isCancelled else { return }
            if loaded != series {
                selection = nil
                series = loaded
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            // Another timeframe's line under this one's name would mislead.
            if series?.timeframe != wanted { series = nil }
        }
        isLoading = false
    }

    // MARK: Fingers

    /// One date for one finger, two for comparing. Empty when they lift.
    func select(_ dates: [Date]) {
        guard let series, isShowingTimeframe else { selection = nil; return }
        let picked = dates.map(series.nearestIndex).sorted()
        let new: Selection? = switch picked.count {
        case 0: nil
        case 1: .point(picked[0])
        default: picked[0] == picked[1] ? .point(picked[0]) : .span(picked[0], picked[1])
        }
        if new != selection { selection = new }
    }

    /// VoiceOver steps through the chart in tenths.
    func step(by direction: Int) {
        guard let series, isShowingTimeframe else { return }
        let last = series.points.count - 1
        let current = if case let .point(index) = selection { index } else { last }
        let next = min(max(current + direction * max(last / 10, 1), 0), last)
        selection = next == last ? nil : .point(next)
    }

    /// Changes about 40 times across the chart, so feedback is a tick and not a buzz.
    var tick: Int? {
        guard let series, let selection else { return nil }
        let stride = max(series.points.count / 40, 1)
        return switch selection {
        case let .point(index): index / stride
        case let .span(first, last): first / stride * 1000 + last / stride
        }
    }
}
