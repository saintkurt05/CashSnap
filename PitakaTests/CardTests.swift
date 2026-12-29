import Foundation
import SwiftData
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

@MainActor
@Suite struct CardOrderTests {
    private func drag(from source: Int, heights: [CGFloat] = [64, 64, 64, 64]) -> CardDrag { CardDrag(id: UUID(), source: source, heights: heights) }
    private func moved(_ drag: CardDrag, by distance: CGFloat) -> CardDrag {
        var drag = drag
        drag.follow(distance)
        drag.moveToNextTarget()
        return drag
    }

    @Test func aCardChangesPlacesOncePastTheMiddle() {
        #expect(moved(drag(from: 1), by: 30).target == 1)
        #expect(moved(drag(from: 1), by: 40).target == 2)
        #expect(moved(drag(from: 1), by: 110).target == 3)
        #expect(moved(drag(from: 1), by: -40).target == 0)
        // Far past either end it stays in the stack.
        #expect(moved(drag(from: 1), by: 5000).target == 3 && moved(drag(from: 1), by: -5000).target == 0)
        #expect(moved(drag(from: 1), by: 5000).offset == CGFloat(152))
    }

    @Test func aTremblingFingerDoesNotSwapBackAndForth() {
        var held = moved(drag(from: 1), by: 37)
        #expect(held.target == 2)
        held.follow(31)
        #expect(held.nextTarget == 2)
        held.follow(27)
        #expect(held.nextTarget == 1)
    }

    @Test func theOthersMakeRoom() {
        let down = moved(drag(from: 1), by: 128)
        #expect((0..<4).map { down.slot(of: $0) } == [0, 3, 1, 2])
        #expect((0..<4).map { down.shift(of: $0) } == [0, 128, -64, -64])
        let up = moved(drag(from: 3), by: -192)
        #expect((0..<4).map { up.slot(of: $0) } == [1, 2, 3, 0])
        // An open card is taller, and moves its neighbors by its whole height.
        let open = moved(drag(from: 0, heights: [250, 64, 64]), by: 40)
        #expect(open.target == 1 && open.shift(of: 1) == -250 && open.shift(of: 2) == 0)
    }

    @Test func theOrderIsKeptAfterReopening() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open() throws -> ModelContainer { try AppStore.makeContainer(url: folder.appending(path: "test.store")) }
        func names(_ context: ModelContext) throws -> [String] {
            try context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)])).filter { !$0.isPocket }.map(\.name)
        }
        do {
            let container = try open(), ledger = LedgerService(context: container.mainContext)
            let cards = try ["Cash", "Landbank", "Old", "Maya", "GCash"].map { try ledger.addAccount(name: $0, kind: .cash) }
            let pocket = try ledger.addAccount(name: "Savings", kind: .cash, parent: cards[3])
            try AccountLifecycleService(context: container.mainContext).archive(cards[2])
            try ledger.setCardOrder([cards[0], cards[3], cards[4], cards[1]].map(\.id))
            #expect(pocket.sortOrder == 0)
        }
        let container = try open()
        #expect(try names(container.mainContext) == ["Cash", "Maya", "GCash", "Landbank", "Old"])
        #expect(try container.mainContext.fetch(FetchDescriptor<Account>()).filter { !$0.isPocket }.map(\.sortOrder).sorted() == [0, 1, 2, 3, 4])
    }

    @Test func aBillStopsUsingAnArchivedCard() throws {
        let f = try Fixture()
        let maya = try f.account("Maya"), wallet = try f.ledger.addAccount(name: "Maya Wallet", kind: .eWallet, parent: maya)
        let bill = RecurringBill(name: "Test", category: .utilities, amount: 5, dueDay: 1, startDate: .now)
        f.context.insert(bill)
        bill.fundingAccount = wallet
        #expect(bill.payableAccount?.id == wallet.id)
        try AccountLifecycleService(context: f.context).archive(maya)
        #expect(bill.payableAccount == nil)
        try AccountLifecycleService(context: f.context).unarchive(maya)
        #expect(bill.payableAccount?.id == wallet.id)
    }
}
