import SwiftData
import SwiftUI

/// The Accounts tab: the card stacks, then coins.
struct AccountsView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @State private var isReordering = false
    @State private var coin: AssetHolding?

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
                    ArchivedAccountsView()
                    if AppDefaults.cryptoEnabled { CoinsSectionView(opened: $coin) }
                }
                .padding(.vertical, Space.s)
            }
            .scrollDisabled(isReordering)
            .themedScreen()
            .navigationTitle("Accounts")
            .toolbar { PrivacyButton() }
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

/// Archived accounts, so archiving can always be undone. Takes no room when there are none.
private struct ArchivedAccountsView: View {
    @Query(filter: #Predicate<Account> { $0.parent == nil && $0.isArchived }, sort: \Account.name) private var accounts: [Account]
    @Environment(\.modelContext) private var context
    @State private var errorMessage: String?

    var body: some View {
        if !accounts.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Archived").font(.headline).foregroundStyle(AppTheme.muted).accessibilityAddTraits(.isHeader)
                ForEach(accounts) { account in
                    HStack(spacing: Space.m) {
                        Text(account.name)
                        Spacer(minLength: 0)
                        Button("Restore") { restore(account) }.frame(minHeight: CardMetrics.hitTarget).contentShape(.rect)
                            .accessibilityLabel("Restore \(account.name)")
                    }
                }
                if let errorMessage { Label(errorMessage, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(AppTheme.caution) }
            }
            .padding(Space.l).themedCard().padding(.horizontal, Space.l)
        }
    }

    private func restore(_ account: Account) {
        do {
            try withAnimation { try LedgerService(context: context).setArchived(false, account) }
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }
}

#Preview("Reorder: hold and drag a card") { PreviewContainer { AccountsView() } }
#Preview("Accounts: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) { ModesPreview { PreviewContainer { AccountsView() } } }
#Preview("Largest text") { PreviewContainer { AccountsView() }.dynamicTypeSize(.accessibility5) }
