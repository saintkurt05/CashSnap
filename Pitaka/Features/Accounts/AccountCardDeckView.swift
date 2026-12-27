import SwiftData
import SwiftUI

/// Accounts as a stack of wallet cards, then crypto as a stack of its own. Every card starts folded to a
/// strip with its name and balance, and opens in place when tapped, one at a time.
/// Put it in a ScrollView inside a NavigationStack.
struct AccountCardDeckView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(filter: #Predicate<Account> { $0.parent == nil && !$0.isArchived }, sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    /// The open card's `AccountCardContent.id`. Kept only while the app runs.
    @State private var openID: String?
    @State private var request: AccountActionRequest?
    @State private var activity: Account?
    /// For previews: the position of an account whose card is already open.
    var previewsOpenCard: Int?

    /// Very large text leaves no room to overlap, so the cards sit one below the other.
    private var overlaps: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        let crypto = CryptoSummary(assets)
        VStack(spacing: overlaps ? CardMetrics.groupGap : Space.m) {
            if accounts.isEmpty {
                ContentUnavailableView("No accounts", systemImage: "creditcard", description: Text("Accounts you add will show here as cards."))
            } else {
                // Not lazy: every card has to be drawn before the one that covers it.
                VStack(spacing: overlaps ? 0 : Space.m) {
                    ForEach(accounts) { account in
                        card(AccountCardContent(account: account), account: account, isCovered: overlaps && account.id != accounts.last?.id)
                    }
                }
            }
            if AppDefaults.cryptoEnabled, crypto.ownedCount > 0 {
                card(AccountCardContent(crypto: crypto, fx: market.fx), account: nil, isCovered: false)
            }
        }
        .padding(.horizontal, Space.l)
        .navigationDestination(item: $activity) { AccountDetailView(account: $0) }
        .onAppear { if let index = previewsOpenCard, accounts.indices.contains(index) { openID = accounts[index].id.uuidString } }
        .sheet(item: $request) { AccountActionSheet(request: $0) }
        .sensoryFeedback(.selection, trigger: openID)
        .sensoryFeedback(.selection, trigger: request?.id) { _, new in new != nil }
    }

    private func card(_ content: AccountCardContent, account: Account?, isCovered: Bool) -> some View {
        let isOpen = openID == content.id
        return VStack(spacing: 0) {
            Button { toggle(content.id) } label: { AccountCardFace(content: content, isOpen: isOpen, offersClosing: true) }
                .buttonStyle(CardPressStyle())
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .accessibilityHint(isOpen ? "Folds the card" : "Opens the card")
                .accessibilityActions { if let account { menuItems(for: account) } }
            if isOpen, let account { buttons(for: account).transition(.opacity) }
        }
        .clipped()
        .background { AccountCardSurface(style: content.style, overhang: isCovered ? CardMetrics.overhang : 0) }
        .contentShape(.contextMenuPreview, CardMetrics.shape)
        .contextMenu { if let account { menuItems(for: account) } }
    }

    private func toggle(_ id: String) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.16)) { openID = openID == id ? nil : id }
    }

    // MARK: Actions

    private func buttons(for account: Account) -> some View {
        let layout = overlaps ? AnyLayout(HStackLayout(spacing: Space.s)) : AnyLayout(VStackLayout(spacing: Space.s))
        return layout {
            Button { activity = account } label: { CardButtonLabel(title: "Activity", symbolName: "list.bullet", style: account.cardStyle) }
                .accessibilityLabel("Activity for \(account.name)")
            Menu { actions(for: account) } label: { CardButtonLabel(title: "Actions", symbolName: "ellipsis", style: account.cardStyle) }
                .accessibilityLabel("Actions for \(account.name)")
        }
        .buttonStyle(CardPressStyle())
        .padding(.horizontal, CardMetrics.padding).padding(.bottom, CardMetrics.padding)
    }

    @ViewBuilder private func menuItems(for account: Account) -> some View {
        Button("Activity", systemImage: "list.bullet") { activity = account }
        actions(for: account)
    }

    private func actions(for account: Account) -> some View {
        ForEach(AccountAction.allCases) { action in
            Button(action.title, systemImage: action.symbolName) { request = AccountActionRequest(action: action, account: account) }
        }
    }
}

private struct CardButtonLabel: View {
    let title: String
    let symbolName: String
    let style: CardStyle

    var body: some View {
        let ink = Color(AccountCardTheme.theme(for: style).ink)
        HStack(spacing: Space.s) {
            Image(systemName: symbolName).accessibilityHidden(true)
            Text(title)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity, minHeight: CardMetrics.hitTarget)
        .background(ink.opacity(0.12), in: .capsule)
        .contentShape(.capsule)
    }
}

/// Dims under the thumb. Nothing moves, so starting a scroll on a card stays calm.
private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

#Preview("Deck, folded: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 700)) {
    ModesPreview { PreviewContainer { NavigationStack { ScrollView { AccountCardDeckView() }.themedScreen() } } }
}
#Preview("Deck, card open: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) {
    ModesPreview { PreviewContainer { NavigationStack { ScrollView { AccountCardDeckView(previewsOpenCard: 0) }.themedScreen() } } }
}
