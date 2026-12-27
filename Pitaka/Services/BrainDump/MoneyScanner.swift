import Foundation

/// Finds amounts in everyday text: "300", "₱1,500.50", "P80", "1.5k", "20 pesos". `Decimal` from start to end.
struct MoneyScanner: Sendable {
    struct Amount: Equatable {
        let value: Decimal
        let range: Range<String.Index>
        /// "$20" when accounts are in pesos. It can't be logged without a rate.
        let isForeign: Bool
        /// A bare whole number under ten, which may be a count: "2 coffees 150".
        let maybeCount: Bool
    }
    var currencyCode = AppDefaults.baseCurrencyCode

    func amounts(in text: String) -> [Amount] {
        let pattern = /(?:(?<before>₱|\$|€|£|¥|\bphp|\busd|\beur|\bp)\s?)?(?<whole>\d{1,3}(?:,\d{3})+|\d+)(?<part>\.\d+)?(?:\s?(?<thousand>k)\b)?(?:\s?(?<after>php|pesos?|piso|usd|dollars?|eur|euros?)\b)?/.ignoresCase()
        return text.matches(of: pattern).compactMap { match in
            guard Self.standsAlone(match.range, in: text) else { return nil }
            let part = match.part.map(String.init) ?? ""
            // "1.500" could mean two things, so it isn't read at all.
            guard match.thousand != nil || part.count <= 3, match.whole.count <= 11,
                  let number = Decimal(string: match.whole.filter { $0 != "," } + part, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            let value = match.thousand == nil ? number : number * 1000
            guard value > 0, value < 1_000_000_000 else { return nil }
            let marker = match.before ?? match.after
            return Amount(value: value, range: match.range, isForeign: marker.map { isForeign($0.lowercased()) } ?? false,
                          maybeCount: marker == nil && match.thousand == nil && part.isEmpty && value < 10)
        }
    }

    /// Rejects 7-11, 8pm, 10:30, 50% and B12.
    private static func standsAlone(_ range: Range<String.Index>, in text: String) -> Bool {
        func joins(_ character: Character?) -> Bool { character.map { $0.isLetter && !isPlaceholder($0) || $0.isNumber || ":%/-.".contains($0) } ?? false }
        let before = text[..<range.lowerBound], after = text[range.upperBound...]
        if joins(before.last), !(before.last == "." || before.last == ":" || before.last == "-") || (before.dropLast().last?.isNumber ?? false) { return false }
        guard let next = after.first else { return true }
        // Punctuation only joins when something follows it: "300." ends a sentence.
        if ":/-.".contains(next) { return !(after.dropFirst().first?.isNumber ?? false) }
        return !joins(next)
    }

    private static func isPlaceholder(_ character: Character) -> Bool { character.unicodeScalars.allSatisfy { (0xE000...0xF8FF).contains($0.value) } }

    private func isForeign(_ marker: String) -> Bool {
        let codes: Set<String> = switch marker {
        case "₱", "p", "php", "peso", "pesos", "piso": ["PHP"]
        case "$", "dollar", "dollars": ["USD", "AUD", "CAD", "SGD", "NZD", "HKD"]
        case "usd": ["USD"]
        case "€", "eur", "euro", "euros": ["EUR"]
        case "£": ["GBP"]
        case "¥": ["JPY", "CNY"]
        default: []
        }
        return !codes.contains(currencyCode)
    }
}
