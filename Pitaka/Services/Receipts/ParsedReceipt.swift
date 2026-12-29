import Foundation

/// What a receipt screenshot says. Anything unclear is nil, never a guess.
struct ParsedReceipt: Sendable, Equatable {
    enum Provider: String, Sendable, CaseIterable { case gcash, maya, landbank, unknown }
    /// High: amount, reference, date and provider were read, and the sums agree. Low: no amount.
    enum Confidence: Sendable { case high, partial, low }
    /// Your own money going into your own wallet: paid in cash at a store or kiosk, or from a linked account.
    enum CashIn: Sendable { case overTheCounter, linked }

    var provider: Provider
    /// Without the fee.
    let amount: Decimal?
    let fee: Decimal?
    let referenceNumber: String?
    let recipientOrMerchant: String?
    let transactionDate: Date?
    /// "expense", "transfer", or "income" for money received.
    let suggestedType: String
    /// The wallet or bank the money went to, when it is one of ours. Equal to `provider` for a cash-in.
    var destination: Provider?
    let cashIn: CashIn?
    let confidence: Confidence
    let rawLines: [String]
    /// A screenshot of a text thread holds several payments: one block each, ready for the brain dump. Otherwise empty.
    var messages: [String] = []
    /// The receiving account or mobile number as printed, possibly masked.
    var destinationAccount: String?
    /// False when the amount, fee and total disagree.
    var sumsAgree = true
}

extension ParsedReceipt.Provider {
    var name: String {
        switch self {
        case .gcash: "GCash"
        case .maya: "Maya"
        case .landbank: "Landbank"
        case .unknown: "Receipt"
        }
    }

    /// Whether a name, logo or line of text means this provider.
    func isNamed(in text: String) -> Bool { position(in: text) != nil }

    private func position(in text: String) -> String.Index? {
        switch self {
        case .gcash: text.firstRange(of: /\bg-?cash\b|\bg-?xchange\b/.ignoresCase())?.lowerBound
        case .maya: text.firstRange(of: /\b(pay)?maya\b/.ignoresCase())?.lowerBound
        case .landbank: text.firstRange(of: /\bland\s?bank\b|\blbp\b/.ignoresCase())?.lowerBound
        case .unknown: nil
        }
    }

    /// The one mentioned first.
    static func named(in text: String) -> Self? {
        allCases.compactMap { provider in provider.position(in: text).map { (provider, $0) } }.min { $0.1 < $1.1 }?.0
    }
}
