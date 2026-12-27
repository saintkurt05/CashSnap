import Foundation
import Testing
import UIKit
@testable import Pitaka

@MainActor
@Suite struct CardTests {
    @Test(arguments: CardStyle.allCases) func everyCardTextColorMeetsContrast(style: CardStyle) {
        let theme = AccountCardTheme.theme(for: style)
        for mode in [UIUserInterfaceStyle.light, .dark] {
            for (name, color) in [("ink", theme.ink), ("muted", theme.mutedInk), ("accent", theme.accent)] {
                let ratio = contrast(color, theme.surface, mode)
                #expect(ratio >= 4.5, "\(style) \(name) is \(ratio) in \(mode == .dark ? "dark" : "light")")
            }
        }
        // The 24h change always uses its dark-mode colors on the violet card.
        if style == .violet { #expect(contrast(UIColor(AppTheme.loss), theme.surface, .dark) >= 4.5 && contrast(UIColor(AppTheme.gain), theme.surface, .dark) >= 4.5) }
    }

    @Test func pocketCardSplitsTheTotalAndNamesTheLastEvent() throws {
        let f = try Fixture()
        let maya = try f.account("Maya")
        let wallet = try f.ledger.addAccount(name: "Maya Wallet", kind: .eWallet, parent: maya)
        let savings = try f.ledger.addAccount(name: "Maya Savings", kind: .eWallet, isSpendable: false, parent: maya)
        #expect(AccountCardContent(account: maya).status == "No activity yet")
        try f.ledger.reconcile(wallet, actualBalance: 1000)
        #expect(AccountCardContent(account: maya).status == "Reconciled today")
        let move = try f.ledger.save(TransactionDraft(type: .transfer, amount: 400, account: wallet, destinationAccount: savings, feeAmount: 15))
        let card = AccountCardContent(account: maya)
        #expect(card.balance == 985 && card.parts.map(\.amount) == [585, 400] && card.parts.map(\.caption) == ["Spendable", "Parked"])
        #expect(card.status == "Updated today")
        #expect(maya.allTransactions.count == 2 && maya.change(from: move) == -15 && savings.change(from: move) == 400)
    }

    @Test func cryptoCardIgnoresWatchedCoinsAndNeverInventsAValue() {
        func coin(_ id: String, _ kind: AssetClass, quantity: Decimal, price: Decimal, change: Decimal?, watched: Bool = false) -> AssetHolding {
            let asset = AssetHolding(coinID: id, symbol: id, name: id, assetClass: kind, isWatchlistOnly: watched)
            asset.quantity = quantity; asset.currentPriceUSD = price; asset.change24hPercent = change
            return asset
        }
        let assets = [coin("usdt", .stablecoin, quantity: 100, price: 1, change: 0), coin("btc", .crypto, quantity: 1, price: 110, change: 10),
                      coin("eth", .crypto, quantity: 5, price: 999, change: 50, watched: true)]
        let summary = CryptoSummary(assets)
        #expect(summary.totalUSD == 210 && summary.stablecoinUSD == 100 && summary.ownedCount == 2 && summary.change24hPercent == 5)
        let fx = FXQuote(rate: 60, source: "Test", publishedAt: .now, fetchedAt: .now)
        #expect(AccountCardContent(crypto: summary, fx: fx).balance == 12600)
        #expect(AccountCardContent(crypto: summary, fx: nil).balance == nil)
        let missing = CryptoSummary(assets + [coin("sol", .crypto, quantity: 1, price: 0, change: nil)])
        #expect(missing.missingPriceCount == 1)
        // A folded card hides its status, so what's wrong has to reach the strip.
        #expect(AccountCardContent(crypto: summary, fx: fx).foldedTag == nil)
        #expect(AccountCardContent(crypto: missing, fx: fx).foldedTag == "1 of 3 not counted" && AccountCardContent(crypto: missing, fx: fx).needsAttention)
        let sample = FXQuote(rate: 60, source: "Sample", publishedAt: .now, fetchedAt: .now, isSample: true)
        #expect(AccountCardContent(crypto: summary, fx: sample).foldedTag == "2 coins, sample prices")
    }
}
