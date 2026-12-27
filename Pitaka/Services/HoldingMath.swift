import Foundation

/// Pure average-cost accounting. Fees are deliberately left out of the average buy price and
/// shown separately, so "average" matches the price the user actually saw.
enum HoldingMath {
    struct Trade: Equatable, Sendable {
        enum Side: Sendable { case buy, sell }
        var side: Side
        var quantity: Decimal
        var unitPriceUSD: Decimal
        var tokenFee: Decimal
        var date: Date
        var createdAt: Date
    }

    struct Position: Equatable, Sendable {
        var quantity: Decimal = 0
        var averageBuyPriceUSD: Decimal = 0
        var realizedPnLUSD: Decimal = 0
    }

    struct Shortfall: Error, Equatable {
        var date: Date
        var held: Decimal
        var needed: Decimal
    }

    static func replay(_ trades: [Trade]) throws -> Position {
        let ordered = trades.sorted { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) }
        var position = Position()
        for trade in ordered {
            switch trade.side {
            case .buy:
                let received = trade.quantity - trade.tokenFee
                let total = position.quantity + received
                if total > 0 {
                    let cost = position.quantity * position.averageBuyPriceUSD + received * trade.unitPriceUSD
                    position.averageBuyPriceUSD = cost / total
                }
                position.quantity = total
            case .sell:
                let removed = trade.quantity + trade.tokenFee
                guard removed <= position.quantity else {
                    throw Shortfall(date: trade.date, held: position.quantity, needed: removed)
                }
                position.realizedPnLUSD += trade.quantity * (trade.unitPriceUSD - position.averageBuyPriceUSD)
                position.quantity -= removed
                if position.quantity == 0 { position.averageBuyPriceUSD = 0 }
            }
        }
        return position
    }
}
