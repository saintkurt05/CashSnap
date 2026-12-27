import SwiftData
import SwiftUI

/// The Accounts tab: the card stacks, then coins.
struct AccountsView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: CardMetrics.groupGap) {
                    AccountCardDeckView()
                    if AppDefaults.cryptoEnabled { CoinsSectionView() }
                }
                .padding(.vertical, Space.s)
            }
            .themedScreen()
            .navigationTitle("Accounts")
            .toolbar { PrivacyButton() }
            .refreshable { await market.refresh(in: context) }
        }
    }
}

#Preview("Accounts: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) { ModesPreview { PreviewContainer { AccountsView() } } }
#Preview("Largest text") { PreviewContainer { AccountsView() }.dynamicTypeSize(.accessibility5) }
