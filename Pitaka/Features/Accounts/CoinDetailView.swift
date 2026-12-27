import SwiftData
import SwiftUI

/// One coin: its price, your position, and your trades.
struct CoinDetailView: View {
    let asset: AssetHolding
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var tradeMode: CoinTradeModel.Mode?
    @State private var removal: Transaction?
    @State private var confirmsRemove = false
    @State private var errorMessage: String?

    private var trades: [Transaction] { asset.trades.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) } }

    var body: some View {
        List {
            Group {
                if let errorMessage { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                priceSection
                if !asset.isWatchlistOnly { positionSection }
                Section {
                    Button("Log a buy", systemImage: "plus") { tradeMode = .buy }
                    if !asset.isWatchlistOnly {
                        Button("Log a sell", systemImage: "minus") { tradeMode = .sell }
                        Button("Convert to another coin", systemImage: "arrow.left.arrow.right") { tradeMode = .convert }
                    }
                } footer: {
                    if asset.isWatchlistOnly { Text("You’re only watching this coin, so it isn’t in your net worth.").foregroundStyle(AppTheme.muted) }
                }
                if !trades.isEmpty {
                    Section(muted: "Trades") {
                        if asset.realizedPnLUSD != 0 {
                            ValueRow("Gain or loss from sales") { SignedAmount(text: Format.usdSigned(asset.realizedPnLUSD), value: asset.realizedPnLUSD).privacyMasked() }
                        }
                        ForEach(trades) { TransactionRow(transaction: $0).swipeToRemove($0, asking: $removal) }
                    }
                }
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
            .themedRows()
        }
        .themedScreen()
        .navigationTitle(asset.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await market.refresh(in: context) }
        .sheet(item: $tradeMode) { CoinTradeSheet(mode: $0, asset: asset, fx: market.fx) }
        .confirmsRemoval(of: $removal)
    }

    private var priceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(asset.hasPrice ? Format.usd(asset.currentPriceUSD) : "No price yet")
                    .font(.system(.largeTitle, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                HStack(spacing: Space.xs) {
                    ChangeLabel(percent: asset.change24hPercent)
                    if asset.change24hPercent != nil { Text("in 24 hours").foregroundStyle(AppTheme.muted) }
                }
                .font(.subheadline)
                if let rate = market.usdRate, asset.hasPrice { Text(Format.money(asset.currentPriceUSD * rate)).font(.subheadline).foregroundStyle(AppTheme.muted) }
            }
            .monospacedDigit().padding(.vertical, Space.xs).accessibilityElement(children: .combine)
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if asset.isSamplePrice { Text("Sample price, not live.").foregroundStyle(AppTheme.caution) }
                else if let updated = asset.priceUpdatedAt { Text("CoinGecko, updated \(Format.age(updated)).").foregroundStyle(AppTheme.muted) }
                MarketStatus()
            }
        }
    }

    private var positionSection: some View {
        Section {
            ValueRow("Quantity") { Text("\(Format.quantity(asset.quantity)) \(asset.symbol)").privacyMasked() }
            ValueRow("Average buy price", Format.usd(asset.averageBuyPriceUSD))
            if asset.hasPrice {
                if let rate = market.usdRate { ValueRow("Value") { Text(Format.money(asset.valueUSD * rate)).privacyMasked() } }
                ValueRow("Value in dollars") { Text(Format.usd(asset.valueUSD)).privacyMasked() }
                ValueRow("Unrealized gain or loss") { ProfitLabel(asset: asset) }
            }
        } header: { Text("You own").foregroundStyle(AppTheme.muted) } footer: { Text("Fees aren’t part of the average buy price.").foregroundStyle(AppTheme.muted) }
    }

    private func setClass(_ assetClass: AssetClass) {
        do { try LedgerService(context: context).setClass(assetClass, of: asset) } catch { errorMessage = error.localizedDescription }
    }

    private func remove() {
        do {
            try LedgerService(context: context).delete(asset)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
