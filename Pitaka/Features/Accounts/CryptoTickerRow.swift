import SwiftUI

/// What the colored badge in the coin list shows. Tapping any badge moves every row to the next one.
enum CoinBadge: String, CaseIterable {
    case percent, change, value, profit

    static let storageKey = "coinBadge"
    var next: CoinBadge { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }
    var caption: String {
        switch self {
        case .percent, .change: "Badges show the change over 24 hours."
        case .value: "Badges show what your coins are worth."
        case .profit: "Badges show your gain or loss since buying."
        }
    }
}

/// A badge's words and color, worked out for one coin.
struct CoinBadgeContent: Equatable {
    var text: String
    /// Decides the color. Nil is neutral.
    var direction: Decimal?
    var isPersonal = false
    var spoken: String

    init(_ badge: CoinBadge, priceUSD: Decimal, percent: Decimal?, valueUSD: Decimal, profitUSD: Decimal, isOwned: Bool, prices: PriceDisplay, usdRate: Decimal?) {
        // Coins you only watch have no value or profit, so they keep showing the market.
        switch isOwned ? badge : badge == .change ? .change : .percent {
        case .percent:
            // A change too small to show isn't a rise or a fall.
            let percent = percent.map { abs($0) < Decimal(5) / 1000 ? 0 : $0 }
            text = percent.map(Format.percentSigned) ?? "–"
            direction = percent
            spoken = percent == nil ? "No 24 hour change" : "24 hour change \(text)"
        case .change:
            let delta = PriceDelta(price: priceUSD, percent: percent)
            text = delta.map { prices.signed($0.amount, digits: prices.digits(forSpan: $0.amount)) } ?? "–"
            direction = delta?.amount
            spoken = delta == nil ? "No 24 hour change" : "24 hour change \(text)"
        case .value:
            // Always in the base currency when a rate is known: this is your money, not the market's.
            let inBase = PriceDisplay(rate: PriceDisplay.isOffered ? usdRate : nil)
            text = Format.price(inBase.convert(valueUSD), code: inBase.code, digits: 2)
            // No sign to explain a color, so none is used.
            direction = nil
            isPersonal = true
            spoken = "Worth \(text)"
        case .profit:
            text = prices.signed(profitUSD, digits: 2)
            direction = profitUSD
            isPersonal = true
            spoken = "Gain or loss since buying \(text)"
        }
    }
}

/// One coin: ticker and name, the week as a line, then the price above a badge.
struct CryptoTickerRow: View {
    let asset: AssetHolding
    let snapshot: CoinMarketSnapshot?
    let prices: PriceDisplay
    let usdRate: Decimal?
    let badge: CoinBadge
    let open: () -> Void
    let nextBadge: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    private var content: CoinBadgeContent {
        CoinBadgeContent(badge, priceUSD: asset.currentPriceUSD, percent: asset.change24hPercent, valueUSD: asset.valueUSD, profitUSD: asset.unrealizedPnLUSD,
                         isOwned: !asset.isWatchlistOnly, prices: prices, usdRate: usdRate)
    }

    var body: some View {
        Button(action: open) {
            layout.padding(.horizontal, Space.l).padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(asset.name), \(asset.symbol)")
        .accessibilityValue(spoken)
        .accessibilityHint("Opens the price chart")
        .accessibilityAction(.default, open)
        .accessibilityAction(named: "Change what badges show", nextBadge)
    }

    @ViewBuilder private var layout: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s) {
                names
                VStack(alignment: .leading, spacing: Space.s) { numbers }
                CryptoSparklineView(prices: snapshot?.sparkline ?? [])
            }
        } else {
            HStack(spacing: Space.m) {
                names.frame(maxWidth: .infinity, alignment: .leading)
                CryptoSparklineView(prices: snapshot?.sparkline ?? [])
                VStack(alignment: .trailing, spacing: Space.xs) { numbers }.environment(\.amountEdge, .trailing)
                    // One width, so the lines stay in a column. Wide enough for bitcoin in pesos.
                    .frame(width: 118, alignment: .trailing)
            }
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(asset.symbol).font(.headline).foregroundStyle(AppTheme.ink)
            Text(asset.name).font(.footnote).foregroundStyle(AppTheme.muted).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            if !asset.isWatchlistOnly {
                HStack(spacing: Space.xs) {
                    Circle().fill(AppTheme.action).frame(width: 5, height: 5)
                    Text(Format.quantity(asset.quantity)).lineLimit(1).minimumScaleFactor(0.7).privacyMasked(width: 48)
                }
                .font(.footnote).monospacedDigit().foregroundStyle(AppTheme.muted)
            }
        }
    }

    @ViewBuilder private var numbers: some View {
        if asset.hasPrice {
            Text(prices.price(asset.currentPriceUSD)).font(.body.weight(.medium)).monospacedDigit().foregroundStyle(AppTheme.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            CoinBadgeButton(content: content, action: nextBadge)
        } else {
            Text("No price yet").font(.subheadline).foregroundStyle(AppTheme.muted)
        }
    }

    private var spoken: String {
        guard asset.hasPrice else { return "No price yet" }
        let owned = asset.isWatchlistOnly ? "watching" : isHidden ? "owned, amount hidden" : "you own \(Format.quantity(asset.quantity))"
        let badge = content.isPersonal && isHidden ? "amount hidden" : content.spoken
        return [asset.isSamplePrice ? "sample price" : nil, prices.price(asset.currentPriceUSD), badge, owned].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The colored pill. Its sign says the same as its color, and its touch area is 44 points tall.
private struct CoinBadgeButton: View {
    let content: CoinBadgeContent
    let action: () -> Void
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    /// With amounts hidden, even the color would tell a gain from a loss.
    private var fill: Color {
        guard let direction = content.direction, !(content.isPersonal && isHidden) else { return AppTheme.fill }
        return direction > 0 ? AppTheme.gainFill : direction < 0 ? AppTheme.lossFill : AppTheme.fill
    }
    private var ink: Color { fill == AppTheme.fill ? AppTheme.ink : AppTheme.onAction }

    var body: some View {
        Button(action: action) {
            Group { if content.isPersonal { label.privacyMasked(width: 56, color: ink) } else { label } }
                .padding(.horizontal, Space.s).padding(.vertical, 5)
                .frame(minWidth: 80, alignment: .trailing)
                .background(fill, in: .rect(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle().inset(by: -9))
        }
        .buttonStyle(RowPressStyle())
    }

    private var label: some View {
        Text(content.text).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
    }
}

/// Dims under the thumb, like the account cards.
private struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
}

/// Dollars or base currency, for every coin price in the app.
struct PriceCurrencyPicker: View {
    @AppStorage(PriceDisplay.storageKey) private var prefersBase = false

    var body: some View {
        if PriceDisplay.isOffered {
            Button { prefersBase.toggle() } label: {
                HStack(spacing: 2) {
                    segment("USD", isOn: !prefersBase)
                    segment(AppDefaults.baseCurrencyCode, isOn: prefersBase)
                }
                .padding(2).background(AppTheme.fill, in: .capsule)
                .frame(minHeight: CardMetrics.hitTarget).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: prefersBase)
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("Coin prices in").accessibilityValue(prefersBase ? AppDefaults.baseCurrencyCode : "USD")
            .accessibilityAction { prefersBase.toggle() }
        }
    }

    private func segment(_ code: String, isOn: Bool) -> some View {
        Text(code).font(.caption.weight(.semibold)).foregroundStyle(isOn ? AppTheme.ink : AppTheme.muted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background { if isOn { Capsule().fill(AppTheme.raised).shadow(color: AppTheme.shadow, radius: 2, y: 1) } }
    }
}

#Preview("Coin list: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 640)) {
    ModesPreview { PreviewContainer { ScrollView { CoinsSectionView(opened: .constant(nil)) }.themedScreen() } }
}
#Preview("Coin list, interactive") { PreviewContainer { ScrollView { CoinsSectionView(opened: .constant(nil)) }.themedScreen() } }
#Preview("Coin list, largest text") { PreviewContainer { ScrollView { CoinsSectionView(opened: .constant(nil)) }.themedScreen() }.dynamicTypeSize(.accessibility5) }
