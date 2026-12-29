import Charts
import SwiftUI

/// A price line that fills its height. Reads fingers and hands them to the model; what they pick is drawn
/// above the line, so dragging never redraws the chart itself.
struct PriceChart: View, Equatable {
    let series: ChartSeries
    let prices: PriceDisplay
    let model: CryptoChartModel

    nonisolated static func == (a: PriceChart, b: PriceChart) -> Bool { a.series == b.series && a.prices == b.prices }

    private var domain: ClosedRange<Double> {
        let low = series.low, high = series.high, spread = high - low
        // A perfectly flat line still needs some height.
        let margin = spread > 0 ? spread * 7 / 100 : max(high / 100, Decimal(1) / 1_000_000)
        return prices.convert(low - margin).plotted...prices.convert(high + margin).plotted
    }

    var body: some View {
        let domain = domain, tint = series.change.amount >= 0 ? AppTheme.gain : AppTheme.loss
        Chart {
            ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                let price = prices.convert(point.price).plotted
                AreaMark(x: .value("Time", point.date), yStart: .value("Bottom", domain.lowerBound), yEnd: .value("Price", price))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", point.date), y: .value("Price", price))
                    .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            RuleMark(y: .value("Start", prices.convert(series.open).plotted))
                .foregroundStyle(AppTheme.muted.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
        }
        .chartLegend(.hidden)
        .chartXScale(domain: series.points[0].date...series.points[series.points.count - 1].date)
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .trailing, values: axisPrices.map(\.plotted)) { mark in
                AxisValueLabel(anchor: .leading) { Text(axisLabel(mark.index)).font(.caption2).monospacedDigit().foregroundStyle(AppTheme.muted).lineLimit(1).fixedSize() }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(AppTheme.hairline)
                AxisValueLabel(format: timeFormat, collisionResolution: .greedy).font(.caption2).foregroundStyle(AppTheme.muted)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame.map({ geometry[$0] }) {
                    ChartSelectionLayer(series: series, prices: prices, model: model, proxy: proxy, plot: frame)
                }
            }
        }
        // Room for the date above the crosshair.
        .padding(.top, Space.xl)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// High, middle and low, in the currency on screen.
    private var axisPrices: [Decimal] {
        let high = prices.convert(series.high), low = prices.convert(series.low)
        return high == low ? [high] : [high, (high + low) / 2, low]
    }
    private func axisLabel(_ index: Int) -> String {
        guard axisPrices.indices.contains(index) else { return "" }
        let span = series.high - series.low
        return Format.price(axisPrices[index], code: prices.code, digits: prices.convert(span) >= 100 ? 0 : prices.digits(forSpan: span))
    }
    private var timeFormat: Date.FormatStyle {
        switch series.timeframe {
        case .day: .dateTime.hour()
        case .week: .dateTime.weekday(.abbreviated)
        case .month: .dateTime.month(.abbreviated).day()
        case .quarter, .halfYear, .yearToDate, .year: .dateTime.month(.abbreviated)
        }
    }
}

/// The crosshair, or the stretch between two fingers.
private struct ChartSelectionLayer: View {
    let series: ChartSeries
    let prices: PriceDisplay
    let model: CryptoChartModel
    let proxy: ChartProxy
    let plot: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.clear).contentShape(.rect)
                .readsChart { places in model.select(places.compactMap { proxy.value(atX: $0 - plot.minX, as: Date.self) }) }
            switch model.selection {
            case let .point(index) where series.points.indices.contains(index): crosshair(index)
            case let .span(first, last) where series.points.indices.contains(last): span(first, last)
            default: EmptyView()
            }
        }
        .sensoryFeedback(.selection, trigger: model.tick) { _, new in new != nil }
    }

    private func place(_ index: Int) -> CGPoint {
        let point = series.points[index]
        let spot = proxy.position(for: (x: point.date, y: prices.convert(point.price).plotted)) ?? .zero
        return CGPoint(x: plot.minX + spot.x, y: plot.minY + spot.y)
    }

    @ViewBuilder private func crosshair(_ index: Int) -> some View {
        let spot = place(index), tint = series.change.amount >= 0 ? AppTheme.gain : AppTheme.loss
        rule(at: spot.x)
        dot(at: spot, tint)
        Text(series.timeframe.label(for: series.points[index].date)).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(AppTheme.ink)
            .fixedSize()
            .modifier(CenteredWithin(x: spot.x, range: 0...plot.maxX))
            .offset(y: plot.minY - 20)
    }

    @ViewBuilder private func span(_ first: Int, _ last: Int) -> some View {
        let from = place(first), to = place(last)
        let tint = series.delta(from: first, to: last).amount >= 0 ? AppTheme.gain : AppTheme.loss
        Rectangle().fill(tint.opacity(0.12)).frame(width: to.x - from.x, height: plot.height).offset(x: from.x, y: plot.minY)
        Path { path in path.addLines((first...last).map(place)) }.stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        rule(at: from.x)
        rule(at: to.x)
        dot(at: from, tint)
        dot(at: to, tint)
    }

    private func rule(at x: CGFloat) -> some View {
        Rectangle().fill(AppTheme.muted.opacity(0.7)).frame(width: 1, height: plot.height).offset(x: x - 0.5, y: plot.minY)
    }
    private func dot(at spot: CGPoint, _ tint: Color) -> some View {
        Circle().fill(tint).stroke(AppTheme.canvas, lineWidth: 2).frame(width: 10, height: 10)
            .background { Circle().fill(tint.opacity(0.25)).frame(width: 24, height: 24) }
            .position(spot)
    }
}

/// Centers a label on a line, but keeps it inside the chart.
private struct CenteredWithin: ViewModifier {
    let x: CGFloat
    let range: ClosedRange<CGFloat>
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .offset(x: min(max(x - width / 2, range.lowerBound), max(range.upperBound - width, range.lowerBound)))
    }
}

extension ChartTimeframe {
    /// As exact as the prices behind it: to the minute for a day, the hour up to three months, then the day.
    func label(for date: Date) -> String {
        switch self {
        case .day: date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        case .week, .month, .quarter: date.formatted(.dateTime.month(.abbreviated).day().hour())
        case .halfYear, .yearToDate, .year: date.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }
}
