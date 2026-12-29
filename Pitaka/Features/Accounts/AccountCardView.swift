import SwiftUI

/// What a card shows, as plain values.
struct AccountCardContent: Identifiable {
    struct Part: Identifiable {
        let id: String
        let name: String
        let caption: String
        let amount: Decimal?
        /// Marked with the card's accent.
        let isHighlighted: Bool
    }

    let id: String
    let name: String
    let tag: String
    var logoName: String?
    let symbolName: String
    let style: CardStyle
    /// Nil when it can't be worked out yet, such as crypto without an exchange rate.
    let balance: Decimal?
    var usd: Decimal?
    var change24hPercent: Decimal?
    var parts: [Part] = []
    let status: String
    var needsAttention = false
    /// Replaces `tag` on a folded card, where `status` is out of sight.
    var foldedTag: String?
}

extension AccountCardContent {
    init(account: Account) {
        let latest = account.allTransactions.first
        self.init(id: account.id.uuidString, name: account.name,
                  // "Cash / Cash" says nothing twice.
                  tag: account.name == account.kind.title ? "On hand" : account.kind.title, logoName: account.displayLogoName,
                  symbolName: account.kind.symbolName, style: account.cardStyle, balance: account.balance,
                  parts: account.sortedPockets.filter { !$0.isArchived }.map {
                      Part(id: $0.id.uuidString, name: $0.name, caption: $0.isSpendable ? "Spendable" : "Parked",
                           amount: $0.balance, isHighlighted: $0.isSpendable)
                  },
                  status: latest.map { "\($0.type == .adjustment ? "Reconciled" : "Updated") \(Self.day($0.date))" } ?? "No activity yet")
    }

    /// Stablecoins and crypto together, converted at `fx`.
    init(crypto: CryptoSummary, fx: FXQuote?) {
        func inBase(_ usd: Decimal) -> Decimal? { fx.map { usd * $0.rate } }
        let status: String
        if crypto.missingPriceCount > 0 {
            status = "\(crypto.missingPriceCount) of \(crypto.ownedCount) coins not counted: no price yet"
        } else if let fx {
            let rate = "\(Format.usd(1)) = \(Format.money(fx.rate))"
            status = crypto.usesSamplePrices || fx.isSample ? "\(rate). Sample prices, not live" : "\(rate), \(Format.age(fx.fetchedAt))"
        } else {
            status = "Needs an exchange rate. Pull down to try again"
        }
        let count = crypto.ownedCount == 1 ? "1 coin" : "\(crypto.ownedCount) coins"
        self.init(id: "crypto", name: "Crypto & stablecoins", tag: count,
                  symbolName: "bitcoinsign", style: .violet, balance: inBase(crypto.totalUSD), usd: crypto.totalUSD,
                  change24hPercent: crypto.change24hPercent,
                  parts: [Part(id: "stable", name: "Stablecoins", caption: "Dollar hedge", amount: inBase(crypto.stablecoinUSD), isHighlighted: true),
                          Part(id: "volatile", name: "Crypto", caption: "Volatile", amount: inBase(crypto.cryptoUSD), isHighlighted: false)],
                  status: status, needsAttention: crypto.missingPriceCount > 0 || fx == nil,
                  foldedTag: crypto.missingPriceCount > 0 ? "\(crypto.missingPriceCount) of \(crypto.ownedCount) not counted"
                      : crypto.usesSamplePrices || fx?.isSample == true ? "\(count), sample prices" : nil)
    }

    private static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "today" }
        if Calendar.current.isDateInYesterday(date) { return "yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// One full card on its own, such as at the top of an account's activity.
struct AccountCardView: View {
    let content: AccountCardContent

    var body: some View {
        AccountCardFace(content: content)
            .background { AccountCardSurface(style: content.style) }
            .accessibilityElement(children: .combine)
    }
}

/// The card's surface and edge. In a stack it reaches down behind the next card by `overhang`.
struct AccountCardSurface: View {
    let style: CardStyle
    var overhang: CGFloat = 0
    /// Held above the stack.
    var isLifted = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = AccountCardTheme.theme(for: style)
        CardMetrics.shape.fill(Color(theme.surface))
            .shadow(color: AppTheme.shadow, radius: 8, y: 4)
            .shadow(color: isLifted ? AppTheme.liftedShadow : .clear, radius: 18, y: 10)
            .overlay {
                // Dark mode has no shadow, so the top edge is what lifts a card off the one behind it.
                if scheme == .dark {
                    CardMetrics.shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom),
                                                   lineWidth: 0.75)
                } else {
                    CardMetrics.shape.strokeBorder(Color(theme.ink).opacity(0.14), lineWidth: 0.5)
                }
            }
            .padding(.bottom, -overhang)
    }
}

/// What is printed on a card, without its surface. Folded, it is only a strip with the balance;
/// open, it adds the large balance, status and pockets. Holds no buttons.
struct AccountCardFace: View {
    let content: AccountCardContent
    var isOpen = true
    /// Shows that tapping folds the card.
    var offersClosing = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var theme: AccountCardTheme { .theme(for: content.style) }
    private var ink: Color { Color(theme.ink) }
    private var muted: Color { Color(theme.mutedInk) }

    var body: some View {
        VStack(alignment: .leading, spacing: CardMetrics.stripPadding) {
            header
            if isOpen {
                VStack(alignment: .leading, spacing: Space.l) {
                    hero
                    if !content.parts.isEmpty { parts }
                }
                .padding(.bottom, CardMetrics.padding - CardMetrics.stripPadding)
                .modifier(FadesInWithoutMotion())
                .transition(.opacity)
            }
        }
        .padding(.horizontal, CardMetrics.padding).padding(.vertical, CardMetrics.stripPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(ink)
        .contentShape(.rect)
    }

    private var header: some View {
        HStack(spacing: Space.m) {
            AccountIcon(logoName: content.logoName, symbolName: content.symbolName, side: CardMetrics.iconSide,
                        symbolColor: Color(theme.accent), symbolBackground: ink.opacity(0.08))
            if isOpen {
                names
                if offersClosing {
                    Spacer(minLength: Space.s)
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(muted).accessibilityHidden(true)
                }
            } else {
                // A long name or a huge amount moves the balance below the name, so neither is cut off.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.m) {
                        names
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Balance").font(CardMetrics.labelFont).foregroundStyle(muted)
                            stripBalance.environment(\.amountEdge, .trailing)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        names
                        stripBalance.minimumScaleFactor(0.6)
                    }
                }
                .modifier(FadesInWithoutMotion())
            }
        }
        .frame(minHeight: CardMetrics.hitTarget)
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(content.name).font(CardMetrics.nameFont)
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                if content.needsAttention, !isOpen { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                Text(isOpen ? content.tag : content.foldedTag ?? content.tag)
            }
            .font(CardMetrics.labelFont).foregroundStyle(muted)
        }
    }

    @ViewBuilder private var stripBalance: some View {
        if let balance = content.balance {
            Text(Format.money(balance)).font(CardMetrics.stripBalanceFont).monospacedDigit().lineLimit(1)
                .contentTransition(.numericText())
                .privacyMasked(color: ink)
        } else {
            Text("No value yet").font(.subheadline).foregroundStyle(muted)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let balance = content.balance {
                Text(Format.money(balance))
                    .font(CardMetrics.balanceFont).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .privacyMasked(width: 160, color: ink)
            } else {
                Text("No value yet").font(.title2.weight(.semibold))
            }
            if let usd = content.usd { dollarLine(usd) }
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                if content.needsAttention { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                Text(content.status)
            }
            .font(CardMetrics.labelFont).foregroundStyle(muted)
        }
    }

    private func dollarLine(_ usd: Decimal) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(spacing: Space.m))
        return layout {
            Text(Format.usd(usd)).monospacedDigit().privacyMasked(color: ink).frame(minWidth: 72, alignment: .leading)
            // Change isn't a balance, so it stays visible. The violet surface is dark in both appearances.
            ChangeLabel(percent: content.change24hPercent).environment(\.colorScheme, .dark)
        }
        .font(.subheadline.weight(.medium))
    }

    /// Two pockets sit side by side; more of them, or very large text, stack as rows.
    private var parts: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Rectangle().fill(ink.opacity(0.14)).frame(height: 1).accessibilityHidden(true)
            let isSplit = content.parts.count <= 2 && !typeSize.isAccessibilitySize
            let layout = isSplit ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.l)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.m))
            layout {
                ForEach(content.parts) { part in
                    partView(part).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func partView(_ part: AccountCardContent.Part) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(part.name).font(CardMetrics.labelFont).foregroundStyle(muted)
            if let amount = part.amount {
                Text(Format.money(amount)).font(CardMetrics.pocketFont).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
                    .privacyMasked(color: ink)
            }
            Text(part.caption).font(CardMetrics.labelFont)
                .foregroundStyle(part.isHighlighted ? Color(theme.accent) : muted)
        }
    }
}

/// With Reduce Motion on, cards change size at once and their contents fade in instead of springing.
private struct FadesInWithoutMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .opacity(isShown || !reduceMotion ? 1 : 0)
            .onAppear { withAnimation(reduceMotion ? .easeOut(duration: 0.25) : nil) { isShown = true } }
    }
}

#Preview("Faces: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 1000)) { ModesPreview { CardFacesPreview() } }

/// Fixed values, so card faces can be judged without a database.
private struct CardFacesPreview: View {
    private func money(_ text: String) -> Decimal { Decimal(string: text) ?? 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: Space.m) {
                AccountCardView(content: AccountCardContent(id: "1", name: "Cash", tag: "On hand", symbolName: "banknote", style: .paper,
                                                            balance: money("2850"), status: "Reconciled today"))
                AccountCardView(content: AccountCardContent(
                    id: "2", name: "Maya", tag: "E-wallet", logoName: "logo-maya", symbolName: "iphone", style: .obsidian,
                    balance: money("97460.50"),
                    parts: [.init(id: "a", name: "Maya Wallet", caption: "Spendable", amount: money("12460.50"), isHighlighted: true),
                            .init(id: "b", name: "Maya Savings", caption: "Parked", amount: money("85000"), isHighlighted: false)],
                    status: "Updated yesterday"))
                AccountCardView(content: AccountCardContent(
                    id: "3", name: "GCash", tag: "E-wallet", logoName: "logo-gcash", symbolName: "iphone", style: .ocean,
                    balance: money("36915.25"),
                    parts: [.init(id: "a", name: "GCash Wallet", caption: "Spendable", amount: money("6915.25"), isHighlighted: true),
                            .init(id: "b", name: "GSave", caption: "Parked", amount: money("30000"), isHighlighted: false)],
                    status: "Updated today"))
                AccountCardView(content: AccountCardContent(id: "4", name: "Landbank", tag: "Bank", logoName: "logo-landbank", symbolName: "building.columns",
                                                            style: .forest, balance: money("48320.75"), status: "Reconciled Dec 20"))
            }
            .padding(Space.l)
        }
        .background(AppTheme.canvas)
    }
}
