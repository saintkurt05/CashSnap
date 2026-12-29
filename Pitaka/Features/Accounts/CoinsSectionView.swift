import SwiftData
import SwiftUI

/// Owned stablecoins, owned crypto and the watchlist, below the account cards.
struct CoinsSectionView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    @AppStorage(CoinBadge.storageKey) private var badge = CoinBadge.percent
    @AppStorage(PriceDisplay.storageKey) private var prefersBase = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var addsCoin = false
    /// The coin whose chart is open: a sheet on iPhone, the pane beside the accounts on the Mac.
    @Binding var opened: AssetHolding?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            // Watched coins are always listed, so the switch sits above everything it changes.
            if !assets.isEmpty { switches }
            ForEach(AssetClass.allCases) { assetClass in
                let owned = assets.filter { !$0.isWatchlistOnly && $0.assetClass == assetClass }
                if !owned.isEmpty { group(assetClass.title, owned) }
            }
            watchlist
            MarketStatus().padding(.horizontal, Space.l)
        }
        .padding(.horizontal, Space.l)
        .sheet(isPresented: $addsCoin) { CoinSearchView() }
        #if os(iOS)
        .sheet(item: $opened) { CryptoDetailChartView(asset: $0) }
        #endif
        .sensoryFeedback(.selection, trigger: badge)
        // A preview or a tab opened on its own still needs prices.
        .task { await market.refreshIfStale(in: context) }
    }

    private var switches: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.m)) : AnyLayout(HStackLayout(spacing: Space.m))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(badge.caption) \(Platform.isMac ? "Click" : "Tap") one to switch.").foregroundStyle(AppTheme.muted)
                if assets.contains(where: \.isSamplePrice) { Text("Sample prices, not live.").foregroundStyle(AppTheme.caution) }
            }
            .font(.footnote).fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            PriceCurrencyPicker().fixedSize()
        }
        .padding(.horizontal, Space.l)
    }

    private var watchlist: some View {
        let watched = assets.filter(\.isWatchlistOnly)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                heading("Watchlist")
                Spacer()
                Button("Add coin", systemImage: "plus") { addsCoin = true }.labelStyle(.titleAndIcon).font(.subheadline)
                    .frame(minHeight: CardMetrics.hitTarget).padding(.trailing, Space.l)
            }
            if watched.isEmpty {
                Text("Coins you follow without owning show here.").foregroundStyle(AppTheme.muted)
                    .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading).background(surface)
            } else { rows(watched) }
        }
    }

    private func group(_ title: String, _ coins: [AssetHolding]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            heading(title)
            rows(coins)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).padding(.horizontal, Space.l)
    }

    private var surface: some View { Color.clear.themedCard(cornerRadius: CardMetrics.cornerRadius) }

    private func rows(_ coins: [AssetHolding]) -> some View {
        VStack(spacing: 0) {
            ForEach(coins) { coin in
                CryptoTickerRow(asset: coin, snapshot: market.snapshots[coin.coinID], prices: PriceDisplay(prefersBase: prefersBase, usdRate: market.usdRate),
                                usdRate: market.usdRate, badge: badge) { opened = coin } nextBadge: { withAnimation(.snappy(duration: 0.25)) { badge = badge.next } }
                if coin.id != coins.last?.id { Divider().padding(.leading, Space.l) }
            }
        }
        .background(surface)
    }
}
