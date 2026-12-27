import SwiftData
import SwiftUI

/// Finds a coin and adds it to the watchlist. It becomes owned once a buy is logged.
struct CoinSearchView: View {
    @State private var model = CoinSearchModel()
    @State private var errorMessage: String?
    @State private var addedCount = 0
    @Query private var assets: [AssetHolding]
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let errorMessage { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    if case let .results(coins) = model.phase { ForEach(coins, content: row) }
                    if model.phase == .searching {
                        ForEach(0..<6, id: \.self) { _ in Text("Placeholder coin").redacted(reason: .placeholder) }.accessibilityHidden(true)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .overlay {
                switch model.phase {
                case .idle: ContentUnavailableView("Search for a coin", systemImage: "magnifyingglass", description: Text("Try a name or ticker, like Solana or USDT."))
                case .empty: ContentUnavailableView.search(text: model.query)
                case let .failed(message): ContentUnavailableView("Search didn’t work", systemImage: "wifi.exclamationmark", description: Text("\(message) Edit your search to try again."))
                case .searching, .results: EmptyView()
                }
            }
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or ticker")
            .autocorrectionDisabled()
            .task(id: model.query) { await model.search(using: market) }
            .navigationTitle("Add a coin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sensoryFeedback(.success, trigger: addedCount)
        }
    }

    private func row(_ coin: CoinSummary) -> some View {
        let isAdded = assets.contains { $0.coinID == coin.id }
        return Button { add(coin) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(coin.name).foregroundStyle(Color.primary)
                    Text(coin.marketCapRank.map { "\(coin.symbol), rank \($0)" } ?? coin.symbol).font(.subheadline).foregroundStyle(AppTheme.muted)
                }
                Spacer()
                Image(systemName: isAdded ? "checkmark" : "plus").foregroundStyle(isAdded ? AnyShapeStyle(AppTheme.muted) : AnyShapeStyle(.tint))
            }
        }
        .disabled(isAdded)
        .accessibilityLabel("\(coin.name), \(coin.symbol)")
        .accessibilityHint(isAdded ? "Already added" : "Adds to your watchlist")
    }

    private func add(_ coin: CoinSummary) {
        do {
            try LedgerService(context: context).watch(coinID: coin.id, symbol: coin.symbol, name: coin.name)
            addedCount += 1
            Task { await market.refresh(in: context) }
        } catch { errorMessage = error.localizedDescription }
    }
}

#Preview { PreviewContainer { CoinSearchView() } }
