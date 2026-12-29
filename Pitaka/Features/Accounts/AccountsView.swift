import SwiftData
import SwiftUI

/// The Accounts tab: the card stacks, then coins.
struct AccountsView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @State private var isReordering = false
    @State private var coin: AssetHolding?
    @State private var newAccount: AccountEdit?

    var body: some View {
        content.onAppear { coin = coin ?? ScreenshotDemo.coin(in: context) }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            stack.frame(minWidth: 380, idealWidth: 420, maxWidth: 460)
            Divider()
            coinPane.frame(maxWidth: .infinity, maxHeight: .infinity).background(AppTheme.canvas)
        }
        #else
        stack
        #endif
    }

    private var stack: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: CardMetrics.groupGap) {
                    AccountCardDeckView(isReordering: $isReordering)
                    if AppDefaults.cryptoEnabled { CoinsSectionView(opened: $coin) }
                    ArchivedAccountsSection()
                }
                .padding(.vertical, Space.s)
            }
            .scrollDisabled(isReordering)
            .themedScreen()
            .navigationTitle("Accounts")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PrivacyButton()
                    // Not a plain plus: that one logs an entry.
                    Button("Add account", systemImage: "rectangle.badge.plus") { newAccount = AccountEdit() }.help("Add account")
                }
            }
            .sheet(item: $newAccount) { _ in AddEditAccountSheet() }
            .refreshable { await market.refresh(in: context) }
        }
    }

    #if os(macOS)
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]

    /// The Mac has room to keep a coin's chart open beside the accounts.
    @ViewBuilder private var coinPane: some View {
        if let coin = coin ?? assets.first(where: { !$0.isWatchlistOnly }) ?? assets.first, coin.modelContext != nil, AppDefaults.cryptoEnabled {
            CryptoDetailChartView(asset: coin) { self.coin = nil }.id(coin.id)
        } else {
            ContentUnavailableView("No coins yet", systemImage: "chart.xyaxis.line", description: Text("Add a coin to see its price here."))
        }
    }
    #endif
}

#Preview("Reorder: hold and drag a card") { PreviewContainer { AccountsView() } }
#Preview("Accounts: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) { ModesPreview { PreviewContainer { AccountsView() } } }
#Preview("Largest text") { PreviewContainer { AccountsView() }.dynamicTypeSize(.accessibility5) }
