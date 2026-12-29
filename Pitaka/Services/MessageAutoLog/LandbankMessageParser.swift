import Foundation

/// Reads two Landbank layouts: the iAccess confirmation email, and the mobile app's Transaction Details screen.
/// Labels and values may share a row, sit on two rows, or all run together on one line.
struct LandbankMessageParser: Sendable {
    var calendar = Calendar.current
    var now = Date.now

    /// True for a finished transaction in either layout.
    static func recognizes(_ text: String) -> Bool { isEmail(text) || isAppScreen(text) }

    private static func isEmail(_ text: String) -> Bool {
        text.matches(of: /\btransaction\s+with\s+reference\s+number\s+\w+\s+has\s+been\s+successfully\s+processed\b/.ignoresCase()).count == 1
    }
    /// The app never prints the bank's name, but its references start with MB.
    private static func isAppScreen(_ text: String) -> Bool {
        text.contains(/\bMB[A-Z]{2,4}\s?\d{10,}/) && text.contains(/\btransfer\s+from\b|\bservice\s+charge\b/.ignoresCase())
            && !text.contains(/\b(unsuccessful|failed|declined|pending)\b/.ignoresCase())
    }

    /// Nil when the text is something else.
    func parse(_ lines: [String]) -> ParsedReceipt? {
        let text = lines.joined(separator: "\n")
        guard Self.recognizes(text) else { return nil }
        let fields = Self.fields(in: text)
        func value(_ labels: String...) -> String? { labels.lazy.compactMap { fields[$0] }.first }

        let reference = text.firstMatch(of: /\breference\s+number\s*:?\s*(?<code>[A-Z]*\d[A-Z0-9]{7,})/.ignoresCase()).map { String($0.code) }
        let bank = value("receiving bank", "transfer to"), account = value("destination account", "transfer to")
        let biller = value("biller name", "biller", "merchant name", "merchant")
        let bankName = bank.map { $0.replacing(/\s*:?\s*[\dXx*•]{4,}\s*$/, with: "").trimmingCharacters(in: .whitespaces) }
        let recipient = value("recipient name") ?? biller ?? bankName

        // The principal and the fee stay apart. The total only checks them, or fills in the one that is missing.
        let total = Self.money(value("total amount"))
        var amount = Self.money(value("transfer amount", "payment amount", "amount")), fee = Self.money(value("fee", "service fee", "instapay fee", "service charge"))
        if amount == nil, let total { amount = total - (fee ?? 0) }
        if fee == nil, let total, let amount, total > amount { fee = total - amount }
        let sumsAgree = total == nil || total == (amount ?? 0) + (fee ?? 0)
        if let sum = amount, sum <= 0 { amount = nil }

        let reader = ReceiptParser(calendar: calendar, now: now)
        let date = value("date and time").flatMap { reader.date(in: [$0]) } ?? reader.date(in: lines)
        let isPayment = biller != nil || text.contains(/\b(bills?\s+payment|payment\s+to\s+biller)\b/.ignoresCase())
        let destination = bank.flatMap { ParsedReceipt.Provider.named(in: $0) }
        let isComplete = reference != nil && date != nil && sumsAgree
        return ParsedReceipt(
            provider: .landbank, amount: amount, fee: fee, referenceNumber: reference, recipientOrMerchant: recipient, transactionDate: date,
            suggestedType: isPayment ? "expense" : "transfer", destination: isPayment || destination == .landbank ? nil : destination, cashIn: nil,
            confidence: amount == nil ? .low : isComplete ? .high : .partial, rawLines: lines,
            destinationAccount: account?.firstMatch(of: /[\dXx*•][\dXx*•\s\-]{2,}[\dXx*•]/).map { $0.0.filter { !$0.isWhitespace && $0 != "-" } }, sumsAgree: sumsAgree)
    }

    // MARK: Fields

    /// What stands between one label and the next. A label counts when it starts a row or ends with a colon.
    private static func fields(in text: String) -> [String: String] {
        let label = /\b(?<name>source\s+account|destination\s+account|receiving\s+bank|recipient\s+name|biller\s+name|biller|merchant\s+name|merchant|transfer\s+amount|payment\s+amount|total\s+amount|service\s+fee|service\s+charge|instapay\s+fee|instapay\s+ref\s+no|date\s+and\s+time|transaction\s+name|transaction\s+date|transfer\s+from|transfer\s+to|amount|fee|purpose|remarks|status)\b[ \t]*(?<colon>:)?/.ignoresCase()
        let found = text.matches(of: label).filter { match in
            match.colon != nil || text[..<match.range.lowerBound].reversed().first { !$0.isWhitespace || $0.isNewline }.map(\.isNewline) ?? true
        }
        var fields: [String: String] = [:]
        for (index, match) in found.enumerated() {
            let end = index + 1 < found.count ? found[index + 1].range.lowerBound : text.endIndex
            let name = match.name.lowercased().replacing(/\s+/, with: " ")
            let value = text[match.range.upperBound..<end].replacing(/\s+/, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            if !value.isEmpty, fields[name] == nil { fields[name] = value }
        }
        return fields
    }

    private static func money(_ text: String?) -> Decimal? {
        guard let match = text?.prefixMatch(of: /(php|₱|p)?\s*(?<whole>\d{1,3}(,\d{3})+|\d+)(?<cents>\.\d{1,2})?(?![\d,])/.ignoresCase()) else { return nil }
        return Decimal(string: match.whole.filter(\.isNumber) + (match.cents.map(String.init) ?? ""), locale: Locale(identifier: "en_US_POSIX"))
    }
}
