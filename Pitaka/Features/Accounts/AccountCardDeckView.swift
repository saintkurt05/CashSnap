import SwiftData
import SwiftUI

/// Accounts as a stack of wallet cards, then crypto as a stack of its own. Every card starts folded to a
/// strip with its name and balance, and opens in place when tapped, one at a time. Hold a card to drag it
/// to another slot; a card dropped in front opens.
/// Put it in a ScrollView inside a NavigationStack.
struct AccountCardDeckView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Account> { $0.parent == nil && !$0.isArchived }, sort: [SortDescriptor<Account>(\.sortOrder), SortDescriptor<Account>(\.name)])
    private var savedAccounts: [Account]
    @Query(sort: \AssetHolding.sortOrder) private var assets: [AssetHolding]
    /// The open card's `AccountCardContent.id`. Kept only while the app runs.
    @State private var openID: String?
    @State private var request: AccountActionRequest?
    @State private var activity: Account?
    @State private var drag: CardDrag?
    @State private var holdStart: CGFloat = 0
    /// What the cards showed when one was lifted. Balances add up every entry, which is too much work for each finger movement.
    @State private var frozen: [UUID: AccountCardContent] = [:]
    /// The order just chosen, until the saved one catches up, so a dropped card never jumps back for a frame.
    @State private var newOrder: [UUID]?
    @State private var sizes = CardSizes()
    @State private var orderFailed = false
    @State private var errorMessage: String?
    @State private var edit: AccountEdit?
    @State private var removal: AccountRemoval?
    /// The account whose options are showing, after a hold that moved nothing.
    @State private var options: Account?
    @State private var didDrag = false
    /// True while a card is held, so the screen can stop scrolling.
    @Binding var isReordering: Bool
    /// For previews: the position of an account whose card is already open.
    var previewsOpenCard: Int?

    init(isReordering: Binding<Bool> = .constant(false), previewsOpenCard: Int? = nil) {
        _isReordering = isReordering
        self.previewsOpenCard = previewsOpenCard
    }

    private var accounts: [Account] {
        guard let newOrder else { return savedAccounts }
        return savedAccounts.sorted { (newOrder.firstIndex(of: $0.id) ?? .max) < (newOrder.firstIndex(of: $1.id) ?? .max) }
    }
    private var failed: Binding<Bool> { Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }) }
    private var spacing: CGFloat { overlaps ? 0 : Space.m }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80) }

    /// Very large text leaves no room to overlap, so the cards sit one below the other.
    private var overlaps: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        stacks
            .onDisappear {
                drag = nil
                isReordering = false
            }
            .onChange(of: drag != nil) { _, isHeld in
                isReordering = isHeld
                if !isHeld { frozen = [:] }
            }
            .onChange(of: savedAccounts.map(\.id)) { newOrder = nil }
            .sensoryFeedback(.impact(weight: .medium), trigger: drag?.id) { _, new in new != nil }
            .sensoryFeedback(.selection, trigger: drag?.target) { old, new in old != nil && new != nil }
    }

    private var stacks: some View {
        let crypto = CryptoSummary(assets)
        let accounts = accounts
        return VStack(spacing: overlaps ? CardMetrics.groupGap : Space.m) {
            if accounts.isEmpty {
                ContentUnavailableView {
                    Label("No accounts", systemImage: "creditcard")
                } description: {
                    Text("Add one to start logging. Each account shows here as a card.")
                } actions: {
                    Button("Add account", systemImage: "plus") { edit = AccountEdit() }.buttonStyle(.borderedProminent).tint(AppTheme.action).foregroundStyle(AppTheme.onAction)
                }
            } else {
                // Not lazy: every card has to be drawn before the one that covers it.
                VStack(spacing: Space.m) {
                    VStack(spacing: spacing) {
                        ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in slot(index, account, of: accounts) }
                    }
                    .dragsCards(canLift: { card(at: $0) != nil }, onChange: hold)
                    caption(count: accounts.count)
                }
            }
            OwedToMeCard()
            if AppDefaults.cryptoEnabled, crypto.ownedCount > 0 {
                card(AccountCardContent(crypto: crypto, fx: market.fx), account: nil, isCovered: false)
            }
        }
        .padding(.horizontal, Space.l)
        .navigationDestination(item: $activity) { AccountDetailView(account: $0) }
        .onAppear { if let index = previewsOpenCard, accounts.indices.contains(index) { openID = accounts[index].id.uuidString } }
        .alert("Nothing was changed", isPresented: failed) {
            Button("OK") {}
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $edit) { AddEditAccountSheet(account: $0.account) }
        .confirmsRemoval(of: $removal)
        .sheet(item: $request) { AccountActionSheet(request: $0) }
        .sensoryFeedback(.selection, trigger: openID)
        .sensoryFeedback(.selection, trigger: request?.id) { _, new in new != nil }
    }

    /// A card in the stack, moved to wherever the drag has put it.
    private func slot(_ index: Int, _ account: Account, of accounts: [Account]) -> some View {
        let isHeld = drag?.id == account.id
        let position = drag?.slot(of: index) ?? index
        return card(frozen[account.id] ?? AccountCardContent(account: account), account: account, isCovered: overlaps && !isHeld && position < accounts.count - 1, isHeld: isHeld)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sizes.card[account.id] = $0 }
            .scaleEffect(isHeld && !reduceMotion ? 1.03 : 1)
            // The held card follows the finger exactly; only its neighbors spring.
            .transaction { if isHeld { $0.animation = nil } } body: { $0.offset(y: drag?.shift(of: index) ?? 0) }
            .zIndex(Double(position) + (isHeld ? 1000 : 0))
    }

    @ViewBuilder private func caption(count: Int) -> some View {
        if orderFailed {
            Label("Couldn’t save the new order. Try again.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(AppTheme.caution)
        } else {
            // VoiceOver has its own hints and actions.
            Text(count > 1 ? Platform.isMac ? "Click to expand • Right-click for options, or drag to reorder" : "Tap to expand • Hold for options, or drag to reorder" : Platform.isMac ? "Click to expand • Right-click for options" : "Tap to expand • Hold for options").font(.footnote).foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center).accessibilityHidden(true)
        }
    }

    private func card(_ content: AccountCardContent, account: Account?, isCovered: Bool, isHeld: Bool = false) -> some View {
        let isOpen = openID == content.id
        return VStack(spacing: 0) {
            Button { toggle(content.id) } label: { AccountCardFace(content: content, isOpen: isOpen, offersClosing: true) }
                .buttonStyle(CardPressStyle())
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .accessibilityHint(isOpen ? "Folds the card" : "Opens the card")
                .accessibilityActions {
                    if let account {
                        menuItems(for: account)
                        moveButtons(for: account)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if let account { sizes.face[account.id] = $0 } }
            if isOpen, let account { buttons(for: account).transition(.opacity) }
        }
        .clipped()
        .modifier(CardOptions(name: content.name, isShown: Binding(get: { account != nil && options?.id == account?.id }, set: { if !$0 { options = nil } })) {
            if let account { manageButtons(for: account) }
        })
        .background { AccountCardSurface(style: content.style, overhang: isCovered ? CardMetrics.overhang : 0, isLifted: isHeld) }
    }

    private func toggle(_ id: String) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.16)) { openID = openID == id ? nil : id }
    }

    // MARK: Reordering

    /// The card under a finger. Cards never overlap each other's strips, so height alone decides.
    /// An open card's buttons don't count: holding those is for the buttons.
    private func card(at y: CGFloat) -> Int? {
        var top: CGFloat = 0
        for (index, account) in accounts.enumerated() {
            guard let height = sizes.card[account.id] else { return nil }
            if y >= top, y < top + height { return y < top + (sizes.face[account.id] ?? height) ? index : nil }
            top += height + spacing
        }
        return nil
    }

    private func hold(_ phase: CardHold, at y: CGFloat) {
        switch phase {
        case .lifted:
            guard drag == nil, let index = card(at: y) else { return }
            let accounts = accounts
            holdStart = y
            didDrag = false
            orderFailed = false
            frozen = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, AccountCardContent(account: $0)) })
            withAnimation(spring) {
                drag = CardDrag(id: accounts[index].id, source: index, heights: accounts.map { sizes.card[$0.id] ?? 0 }, spacing: spacing)
            }
        case .moved:
            drag?.follow(y - holdStart)
            // A resting finger always trembles a little.
            if abs(y - holdStart) > 8 { didDrag = true }
            if let drag, drag.nextTarget != drag.target { withAnimation(spring) { self.drag?.moveToNextTarget() } }
        case .dropped:
            // Held and let go in place: the card's options, as a long press shows elsewhere.
            if !didDrag, !Platform.isMac, let id = drag?.id { options = accounts.first { $0.id == id } }
            drop()
        case .cancelled: withAnimation(spring) { drag = nil }
        }
    }

    private func drop() {
        guard let drag else { return }
        var ids = accounts.map(\.id)
        guard drag.target != drag.source, ids.indices.contains(drag.source), ids[drag.source] == drag.id, drag.target < ids.count else {
            withAnimation(spring) { self.drag = nil }
            return
        }
        let front = ids.last
        ids.insert(ids.remove(at: drag.source), at: drag.target)
        // The new layout and the end of the drag share one animation, so the card glides from the finger to its slot.
        withAnimation(spring) {
            newOrder = ids
            self.drag = nil
            if ids.last != front { openID = ids.last?.uuidString }
        }
        save(ids)
    }

    /// The same change without dragging.
    private func move(_ account: Account, by step: Int) {
        var ids = accounts.map(\.id)
        guard let index = ids.firstIndex(of: account.id), ids.indices.contains(index + step) else { return }
        ids.swapAt(index, index + step)
        withAnimation(spring) { newOrder = ids }
        orderFailed = false
        save(ids)
        if !orderFailed { AccessibilityNotification.Announcement("\(account.name), card \(index + step + 1) of \(ids.count)").post() }
    }

    private func save(_ ids: [UUID]) {
        do { try LedgerService(context: context).setCardOrder(ids) } catch {
            withAnimation(spring) { newOrder = nil }
            orderFailed = true
        }
    }

    // MARK: Actions

    private func buttons(for account: Account) -> some View {
        let layout = overlaps ? AnyLayout(HStackLayout(spacing: Space.s)) : AnyLayout(VStackLayout(spacing: Space.s))
        return layout {
            Button { activity = account } label: { CardButtonLabel(title: "Activity", symbolName: "list.bullet", style: account.cardStyle) }
                .accessibilityLabel("Activity for \(account.name)")
            Menu {
                actions(for: account)
                Section { moveButtons(for: account) }
            } label: { CardButtonLabel(title: "Actions", symbolName: "ellipsis", style: account.cardStyle) }
                .accessibilityLabel("Actions for \(account.name)")
        }
        .buttonStyle(CardPressStyle())
        .padding(.horizontal, CardMetrics.padding).padding(.bottom, CardMetrics.padding)
    }

    @ViewBuilder private func menuItems(for account: Account) -> some View {
        Button("Activity", systemImage: "list.bullet") { activity = account }
        actions(for: account)
    }

    @ViewBuilder private func actions(for account: Account) -> some View {
        ForEach(AccountAction.allCases) { action in
            Button(action.title, systemImage: action.symbolName) { request = AccountActionRequest(action: action, account: account) }
        }
        Section { manageButtons(for: account) }
    }

    @ViewBuilder private func manageButtons(for account: Account) -> some View {
        Button("Edit account", systemImage: "pencil") { edit = AccountEdit(account: account) }
        Button("Archive account", systemImage: "archivebox") { archive(account) }
        Button("Delete account", systemImage: "trash", role: .destructive) {
            do { removal = try AccountRemoval(account, in: context) } catch { errorMessage = error.localizedDescription }
        }
    }

    @ViewBuilder private func moveButtons(for account: Account) -> some View {
        if account.id != accounts.first?.id { Button("Move up", systemImage: "arrow.up") { move(account, by: -1) } }
        if account.id != accounts.last?.id { Button("Move down", systemImage: "arrow.down") { move(account, by: 1) } }
    }

    private func archive(_ account: Account) {
        do { try withAnimation(spring) { try AccountLifecycleService(context: context).archive(account) } } catch { errorMessage = error.localizedDescription }
    }
}

/// Measured card heights. Not observed: they're only read when a card is lifted.
@MainActor private final class CardSizes {
    var card: [UUID: CGFloat] = [:]
    /// Without the buttons of an open card.
    var face: [UUID: CGFloat] = [:]
}

/// The options of one card: right-click on the Mac. On iPhone, holding already lifts the card, so letting go shows them.
private struct CardOptions<Items: View>: ViewModifier {
    let name: String
    @Binding var isShown: Bool
    @ViewBuilder let items: Items

    func body(content: Content) -> some View {
        #if os(macOS)
        content.contextMenu { items }
        #else
        content.confirmationDialog(name, isPresented: $isShown, titleVisibility: .visible) { items }
        #endif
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
