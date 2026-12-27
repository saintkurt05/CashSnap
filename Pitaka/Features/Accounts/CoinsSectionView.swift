import SwiftData
import SwiftUI

/// Owned stablecoins, owned crypto and the watchlist, below the account cards.
struct CoinsSectionView: View {
    @Environment(MarketStore.self) private var market
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    @State private var addsCoin = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(AssetClass.allCases) { assetClass in
                let owned = assets.filter { !$0.isWatchlistOnly && $0.assetClass == assetClass }
                if !owned.isEmpty { group(assetClass.title, owned) }
            }
            watchlist
            MarketStatus().padding(.horizontal, Space.l)
        }
        .padding(.horizontal, Space.l)
        .sheet(isPresented: $addsCoin) { CoinSearchView() }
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
                NavigationLink { CoinDetailView(asset: coin) } label: {
                    CoinRow(asset: coin, rate: market.usdRate)
                        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                        .frame(maxWidth: .infinity, minHeight: CardMetrics.hitTarget, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
                if coin.id != coins.last?.id { Divider().padding(.leading, Space.l) }
            }
        }
        .background(surface)
    }
}

/// Owned coins lead with what they're worth; watched coins lead with their price.
struct CoinRow: View {
    let asset: AssetHolding
    let rate: Decimal?

    var body: some View {
        AdaptiveRow {
            Text(asset.name)
            Group {
                if asset.isWatchlistOnly {
                    Text(asset.symbol)
                } else {
                    Text("\(Format.quantity(asset.quantity)) \(asset.symbol)").privacyMasked()
                    if asset.hasPrice { Text("Price \(Format.usd(asset.currentPriceUSD))") }
                    if asset.assetClass == .crypto { Text("Avg buy \(Format.usd(asset.averageBuyPriceUSD))") }
                }
            }
            .font(.subheadline).foregroundStyle(AppTheme.muted)
            if asset.isSamplePrice { Text("Sample price").font(.footnote).foregroundStyle(AppTheme.caution) }
        } trailing: {
            if !asset.hasPrice {
                Text("No price yet").foregroundStyle(AppTheme.muted)
            } else if asset.isWatchlistOnly {
                Text(Format.usd(asset.currentPriceUSD))
                ChangeLabel(percent: asset.change24hPercent).font(.subheadline)
            } else {
                Text(rate.map { Format.money(asset.valueUSD * $0) } ?? Format.usd(asset.valueUSD)).privacyMasked()
                HStack(spacing: Space.xs) {
                    ChangeLabel(percent: asset.change24hPercent)
                    if asset.change24hPercent != nil { Text("24h").foregroundStyle(AppTheme.muted).accessibilityHidden(true) }
                }
                .font(.subheadline)
                if asset.assetClass == .crypto { ProfitLabel(asset: asset, isNamedAloud: true).font(.subheadline) }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

/// Unrealized gain or loss, in dollars and as a percentage of cost.
struct ProfitLabel: View {
    let asset: AssetHolding
    /// For rows that don't already name the number on screen.
    var isNamedAloud = false

    var body: some View {
        let text = Format.usdSigned(asset.unrealizedPnLUSD) + (asset.unrealizedPnLPercent.map { " (\(Format.percentSigned($0)))" } ?? "")
        SignedAmount(text: text, value: asset.unrealizedPnLUSD)
            .accessibilityLabel(isNamedAloud ? "Unrealized gain or loss \(text)" : text)
            .privacyMasked()
    }
}
