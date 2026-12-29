import Foundation

/// Decides whether a message that arrived on its own is a finished payment. Stricter than the receipt rules it uses,
/// because nobody checks the entry first.
struct BankMessageParser: Sendable {
    enum Result: Equatable, Sendable {
        case payment(ParsedReceipt)
        /// A code, a login alert, an advert or a failed payment.
        case ignored
        /// Looks like a payment, but something needed is missing.
        case unclear
    }
    var calendar = Calendar.current
    var now = Date.now

    /// `bank` is used only when the message doesn't name one.
    func parse(_ message: String, bank: ParsedReceipt.Provider? = nil) -> Result {
        let text = message.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\r", with: "\n")
        guard Self.isPayment(text) else { return .ignored }
        var receipt = ReceiptParser(calendar: calendar, now: now).parse(text.components(separatedBy: "\n"))
        if receipt.provider == .unknown, let bank { receipt.provider = bank; if receipt.cashIn != nil { receipt.destination = bank } }
        // The reference is what keeps a message from being logged twice.
        guard receipt.amount != nil, receipt.referenceNumber != nil, receipt.sumsAgree, receipt.messages.isEmpty else { return .unclear }
        return .payment(receipt)
    }

    private static func isPayment(_ text: String) -> Bool {
        if LandbankMessageParser.recognizes(text) { return true }
        let code = /\b(otp|one[\s\-]time\s+(pin|password|passcode)|verification\s+code|passcode|mpin)\b[^.]{0,40}?\b\d{4,8}\b|\b\d{4,8}\b\s+is\s+your\b/.ignoresCase()
        let refused = /\b(unsuccessful|failed|declined|insufficient|not\s+(been\s+)?(successful|processed)|could\s?n.t|was\s+cancelled)\b/.ignoresCase()
        guard !text.contains(code), !text.contains(refused) else { return false }
        return text.contains(/\byou(\s+have|.ve)?\s+(successfully\s+)?(paid|sent|received|transferred|withdrawn|withdrew)\b[^.]*?(₱|\bphp|\bp)\s?\d/.ignoresCase())
            || text.contains(/(₱|\bphp|\bp)\s?[\d,]+(\.\d{2})?\s+(has\s+been|have\s+been|was|is)\s+(successfully\s+)?(debited|credited|charged|sent|transferred|withdrawn|paid)\b/.ignoresCase())
            || text.contains(/\b(payment|purchase|transfer|withdrawal)\s+of\s+(₱|php|p)\s?\d[^.]*(\.\d{2})?.*\b(successful|successfully|completed|charged)\b/.ignoresCase())
    }
}

enum PaymentReference {
    /// One spelling for one payment: "6361 0000 2222" and "636100002222", "LBP-2025…" and "2025…".
    static func canonical(_ text: String) -> String {
        let plain = text.uppercased().filter { $0.isLetter || $0.isNumber }
        return plain.hasPrefix("LBP") && plain.count > 12 && plain.dropFirst(3).allSatisfy(\.isNumber) ? String(plain.dropFirst(3)) : plain
    }
}
