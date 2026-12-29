import SwiftData
import SwiftUI

/// One coin in a sheet: its price over time, your position, the market, and your trades.
struct CryptoDetailChartView: View {
    let asset: AssetHolding
    /// Called after the coin is removed, where there is no sheet to close.
    var onRemove: () -> Void = {}
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceDisplay.storageKey) private var prefersBase = false
    @State private var model = CryptoChartModel()
    @State private var tradeMode: CoinTradeModel.Mode?
    @State private var removal: Transaction?
    @State private var edit: EntryEdit?
    @State private var confirmsRemove = false
    @State private var errorMessage: String?

    private var prices: PriceDisplay { PriceDisplay(prefersBase: prefersBase, usdRate: market.usdRate) }
    private var trades: [Transaction] { asset.trades.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) } }

    var body: some View {
        NavigationStack {
            // A removed coin can't be read any more, and the sheet takes a moment to close.
            if asset.modelContext != nil { page }
        }
        .presentationDragIndicator(.visible)
    }

    private var page: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Space.l) {
                    ChartHeader(asset: asset, model: model, prices: prices)
                    chart
                    TimeframeBar(timeframe: $model.timeframe)
                }
                .padding(.horizontal, Space.xs)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            Group {
                if let errorMessage { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                if asset.isWatchlistOnly { watchingSection } else { positionSection }
                marketSection
                if !trades.isEmpty { tradesSection }
                settingsSection
            }
            .themedRows()
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .themedScreen()
        // Page-colored, so rows don't show between the buttons as they scroll under.
        #if os(iOS)
        .navigationTitle(asset.name)
        .toolbarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbarBackground(AppTheme.canvas, for: .navigationBar).toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { PrivacyButton() }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        #endif
        .task { await market.refreshIfStale(in: context, after: 60) }
        .task(id: model.timeframe) { await model.load(asset, from: market) }
        .refreshable {
            await market.refresh(in: context)
            await model.load(asset, from: market)
        }
        .sheet(item: $tradeMode) { CoinTradeSheet(mode: $0, asset: asset, fx: market.fx) }
        .confirmsRemoval(of: $removal)
        .editsEntries($edit)
    }

    // MARK: Chart

    private var chart: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ZStack {
                if let series = model.series {
                    PriceChart(series: series, prices: prices, model: model).equatable()
                        .opacity(model.isShowingTimeframe ? 1 : 0.35)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Price chart, \(series.timeframe.periodName)")
                        .accessibilityValue(spoken(series))
                        .accessibilityAdjustableAction { model.step(by: $0 == .increment ? 1 : -1) }
                } else if model.isLoading {
                    ProgressView("Loading prices").foregroundStyle(AppTheme.muted)
                } else {
                    ContentUnavailableView("No chart yet", systemImage: "chart.xyaxis.line")
                }
            }
            .frame(maxWidth: .infinity).frame(height: Platform.isMac ? 380 : 260)
            .animation(.smooth(duration: 0.35), value: model.series)
            if let rate = prices.rate { Text("Converted at \(Format.symbol)\(Format.rate(rate))/USD").font(.footnote).monospacedDigit().foregroundStyle(AppTheme.muted) }
            if let message = model.errorMessage {
                HStack(alignment: .firstTextBaseline) {
                    Label(model.isShowingTimeframe ? "\(message) This chart is from \(Format.age(model.series?.fetchedAt ?? .now))." : message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(AppTheme.caution).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Space.s)
                    Button("Try again") { Task { await model.load(asset, from: market) } }.buttonStyle(.borderless).fixedSize()
                        .frame(minHeight: CardMetrics.hitTarget).contentShape(.rect)
                }
                .font(.footnote)
            } else if model.series?.isSample == true {
                Text("Sample chart, not live.").font(.footnote).foregroundStyle(AppTheme.caution)
            }
        }
    }

    private func spoken(_ series: ChartSeries) -> String {
        if case let .point(index) = model.selection { return "\(prices.price(series.points[index].price)), \(series.timeframe.label(for: series.points[index].date))" }
        let change = series.change.percent.map(Format.percentSigned) ?? ""
        return "\(change), high \(prices.price(series.high)), low \(prices.price(series.low))"
    }

    // MARK: Numbers

    private var watchingSection: some View {
        Section {
            Button("Log a buy", systemImage: "plus") { tradeMode = .buy }
        } footer: { Text("You’re only watching this coin, so it isn’t in your net worth.").foregroundStyle(AppTheme.muted) }
    }

    private var positionSection: some View {
        let inBase = PriceDisplay(rate: PriceDisplay.isOffered ? market.usdRate : nil)
        return Section {
            StatGrid {
                Stat("Quantity") { Text("\(Format.quantity(asset.quantity)) \(asset.symbol)").privacyMasked() }
                Stat("Average buy price") { Text(prices.price(asset.averageBuyPriceUSD)).privacyMasked() }
                if asset.hasPrice {
                    Stat("Current value") {
                        Text(inBase.price(asset.valueUSD, digits: 2)).privacyMasked()
                        if inBase.rate != nil { Text(Format.usd(asset.valueUSD)).font(.footnote).foregroundStyle(AppTheme.muted).privacyMasked() }
                    }
                    Stat("Unrealized gain or loss") {
                        SignedAmount(text: inBase.signed(asset.unrealizedPnLUSD, digits: 2), value: asset.unrealizedPnLUSD).privacyMasked()
                        if let percent = asset.unrealizedPnLPercent { SignedAmount(text: Format.percentSigned(percent), value: percent).font(.footnote).privacyMasked() }
                    }
                }
            }
            tradeButtons
        } header: { Text("Your position").foregroundStyle(AppTheme.muted) } footer: { Text("Fees aren’t part of the average buy price.").foregroundStyle(AppTheme.muted) }
    }

    private var tradeButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) { tradeButtonRow }
            VStack(spacing: Space.s) { tradeButtonRow }
        }
        .padding(.vertical, Space.xs)
    }
    @ViewBuilder private var tradeButtonRow: some View {
        ForEach(CoinTradeModel.Mode.allCases) { mode in
            Button { tradeMode = mode } label: {
                Text(mode.rawValue).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                    .foregroundStyle(mode == .buy ? AppTheme.onAction : AppTheme.ink)
                    .padding(.horizontal, Space.s)
                    .frame(maxWidth: .infinity, minHeight: CardMetrics.hitTarget)
                    .background(mode == .buy ? AppTheme.action : AppTheme.fill, in: .capsule).contentShape(.capsule)
            }
            // Keeps the buttons apart inside one list row.
            .buttonStyle(.borderless)
            .accessibilityLabel("Log a \(mode == .convert ? "conversion" : mode.rawValue.lowercased())")
        }
    }

    private var marketSection: some View {
        let snapshot = market.snapshots[asset.coinID]
        return Section {
            StatGrid {
                stat("24h high", snapshot?.high24h) { prices.price($0) }
                stat("24h low", snapshot?.low24h) { prices.price($0) }
                stat("Market cap", snapshot?.marketCap, prices.compact)
                stat("24h volume", snapshot?.volume24h, prices.compact)
            }
        } header: { Text("Market").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if asset.isSamplePrice { Text("Sample prices, not live.").font(.footnote).foregroundStyle(AppTheme.caution) }
                else if let updated = asset.priceUpdatedAt { Text("CoinGecko, updated \(Format.age(updated)).").font(.footnote).foregroundStyle(AppTheme.muted) }
                MarketStatus()
            }
        }
    }

    private func stat(_ label: String, _ value: Decimal?, _ format: @escaping (Decimal) -> String) -> some View {
        Stat(label) { Text(value.map(format) ?? "Not available").foregroundStyle(value == nil ? AppTheme.muted : AppTheme.ink) }
    }

    private var tradesSection: some View {
        Section(muted: "Trades") {
            if asset.realizedPnLUSD != 0 {
                ValueRow("Gain or loss from sales") { SignedAmount(text: Format.usdSigned(asset.realizedPnLUSD), value: asset.realizedPnLUSD).privacyMasked() }
            }
            ForEach(trades) { TransactionRow(transaction: $0).tapToEdit($0, with: $edit).swipeToRemove($0, asking: $removal) }
        }
    }

    private var settingsSection: some View {
        Section {
            Picker("Counts as", selection: Binding(get: { asset.assetClass }, set: setClass)) {
                Text("Stablecoin").tag(AssetClass.stablecoin)
                Text("Crypto").tag(AssetClass.crypto)
            }
            if trades.isEmpty {
                Button("Remove from watchlist", role: .destructive) { confirmsRemove = true }
                    .confirmationDialog("Remove \(asset.name) from your watchlist?", isPresented: $confirmsRemove, titleVisibility: .visible) {
                        Button("Remove", role: .destructive, action: remove)
                    }
            }
        }
    }

    private func setClass(_ assetClass: AssetClass) {
        do { try LedgerService(context: context).setClass(assetClass, of: asset) } catch { errorMessage = error.localizedDescription }
    }

    private func remove() {
        do {
            try LedgerService(context: context).delete(asset)
            onRemove()
            if !Platform.isMac { dismiss() }
        } catch { errorMessage = error.localizedDescription }
    }
}

/// Ticker, price and change. The only part of the screen that follows a finger.
private struct ChartHeader: View {
    let asset: AssetHolding
    let model: CryptoChartModel
    let prices: PriceDisplay
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Reading {
        var hero: String
        var delta: PriceDelta?
        /// The amount is already the hero while comparing two dates.
        var showsAmount = true
        var when: String
    }

    private var reading: Reading {
        let live = asset.hasPrice ? prices.price(asset.currentPriceUSD) : "No price yet"
        guard let series = model.series, model.isShowingTimeframe else { return Reading(hero: live, delta: nil, when: model.timeframe.periodName) }
        let digits = heroDigits(series)
        switch model.selection {
        case let .point(index):
            return Reading(hero: prices.price(series.points[index].price, digits: digits), delta: series.delta(from: 0, to: index), when: series.timeframe.label(for: series.points[index].date))
        case let .span(first, last):
            let delta = series.delta(from: first, to: last)
            return Reading(hero: prices.signed(delta.amount, digits: digits), delta: delta, showsAmount: false,
                           when: "\(series.timeframe.label(for: series.points[first].date)) – \(series.timeframe.label(for: series.points[last].date))")
        case nil:
            guard asset.hasPrice else { return Reading(hero: live, delta: series.change, when: series.timeframe.periodName) }
            return Reading(hero: prices.price(asset.currentPriceUSD, digits: digits), delta: PriceDelta(from: series.open, to: asset.currentPriceUSD), when: series.timeframe.periodName)
        }
    }
    private func heroDigits(_ series: ChartSeries) -> Int { prices.digits(forSpan: series.high - series.low) }

    var body: some View {
        let reading = reading
        VStack(alignment: .leading, spacing: Space.s) {
            identity
            VStack(alignment: .leading, spacing: 2) {
                Text(reading.hero).font(.system(.largeTitle, weight: .bold)).foregroundStyle(AppTheme.ink)
                    .lineLimit(1).minimumScaleFactor(0.5)
                change(reading).font(.subheadline.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
            }
            .monospacedDigit().contentTransition(.numericText())
            // Rolling digits would lag behind a moving finger.
            .animation(model.selection == nil ? .smooth(duration: 0.3) : nil, value: reading.hero)
            .accessibilityElement(children: .combine)
        }
    }

    private var identity: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(alignment: .center, spacing: Space.s))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(asset.symbol).font(.title2.weight(.bold)).foregroundStyle(AppTheme.ink)
                Text(asset.name).font(.subheadline).foregroundStyle(AppTheme.muted).lineLimit(1)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            TagLabel(text: asset.isWatchlistOnly ? "Watchlist" : "Owned", color: asset.isWatchlistOnly ? AppTheme.muted : .accentColor)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            PriceCurrencyPicker().fixedSize()
        }
    }

    private func change(_ reading: Reading) -> Text {
        let when = Text(reading.when).foregroundStyle(AppTheme.muted)
        guard let delta = reading.delta, let series = model.series else { return when }
        let percent = delta.percent.map(Format.percentSigned)
        let amount = prices.signed(delta.amount, digits: heroDigits(series))
        let words = reading.showsAmount ? amount + (percent.map { " (\($0))" } ?? "") : percent ?? amount
        let tint = delta.amount > 0 ? AppTheme.gain : delta.amount < 0 ? AppTheme.loss : AppTheme.muted
        return Text("\(Text(words).foregroundStyle(tint))\(Text(" • ").foregroundStyle(AppTheme.muted))\(when)")
    }
}

/// 1D to 1Y. Scrolls sideways only when large text needs the room.
private struct TimeframeBar: View {
    @Binding var timeframe: ChartTimeframe
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buttons
            ScrollView(.horizontal) { buttons }.scrollIndicators(.hidden)
        }
        .sensoryFeedback(.selection, trigger: timeframe)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            ForEach(ChartTimeframe.allCases) { option in
                let isOn = option == timeframe
                Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { timeframe = option } } label: {
                    Text(option.rawValue).font(.footnote.weight(.semibold)).monospacedDigit().fixedSize()
                        .foregroundStyle(isOn ? AppTheme.ink : AppTheme.muted)
                        .padding(.horizontal, Space.s).padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background { if isOn { Capsule().fill(AppTheme.fill).matchedGeometryEffect(id: "pill", in: pill) } }
                        .frame(minWidth: CardMetrics.hitTarget, minHeight: CardMetrics.hitTarget).contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(option.periodName).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Two columns, or one when text is very large.
private struct StatGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.l, alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: Space.l) { content }
            .padding(.vertical, Space.xs)
    }
}

private struct Stat<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value
    init(_ label: String, @ViewBuilder value: () -> Value) { self.label = label; self.value = value() }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(AppTheme.muted)
            Group { value }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CoinPreview: View {
    let coinID: String
    @Query private var assets: [AssetHolding]
    var body: some View { if let asset = assets.first(where: { $0.coinID == coinID }) { CryptoDetailChartView(asset: asset) } }
}

#Preview("Bitcoin, light") { PreviewContainer { CoinPreview(coinID: "bitcoin") }.preferredColorScheme(.light) }
#Preview("Bitcoin, dark") { PreviewContainer { CoinPreview(coinID: "bitcoin") }.preferredColorScheme(.dark) }
#Preview("Bitcoin, privacy on") { PreviewContainer { CoinPreview(coinID: "bitcoin") }.environment(\.isPrivacyModeEnabled, true) }
#Preview("Ethereum, watched") { PreviewContainer { CoinPreview(coinID: "ethereum") } }
#Preview("Offline") { PreviewContainer(failure: .offline) { CoinPreview(coinID: "bitcoin") } }
