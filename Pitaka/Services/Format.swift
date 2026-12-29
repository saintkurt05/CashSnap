import Foundation

/// Every number the app shows or reads goes through here. `money` is the base currency.
enum Format {
    static func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: AppDefaults.baseCurrencyCode).presentation(.narrow).precision(.fractionLength(2)))
    }
    /// The base currency's symbol, for labels beside a text field.
    static var symbol: String {
        let prefix = String(money(0).prefix { !$0.isNumber }).trimmed
        return prefix.isEmpty ? "\(AppDefaults.baseCurrencyCode) " : prefix
    }
    static func moneyWhole(_ value: Decimal) -> String {
        value.formatted(.currency(code: AppDefaults.baseCurrencyCode).presentation(.narrow).precision(.fractionLength(0)))
    }
    /// Without cents when there are none: "₱600", "₱600.50".
    static func moneyShort(_ value: Decimal) -> String {
        editable(value).contains { !$0.isNumber } ? money(value) : moneyWhole(value)
    }
    static func moneySigned(_ value: Decimal) -> String {
        value.formatted(.currency(code: AppDefaults.baseCurrencyCode).presentation(.narrow).precision(.fractionLength(2)).sign(strategy: .always(showZero: false)))
    }
    /// Any supported currency, for bills billed in dollars.
    static func amount(_ value: Decimal, code: String) -> String {
        value.formatted(.currency(code: code).presentation(.narrow).precision(.fractionLength(2)))
    }
    static func usd(_ value: Decimal) -> String { price(value, code: "USD") }
    static func usdSigned(_ value: Decimal) -> String {
        value.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(2)).sign(strategy: .always(showZero: false)))
    }
    /// A coin price in any currency. Give `digits` to line prices up; without it, prices under one get more.
    static func price(_ value: Decimal, code: String, digits: Int? = nil, isSigned: Bool = false) -> String {
        let range = digits.map { $0...$0 } ?? (abs(value) > 0 && abs(value) < 1 ? 2...6 : 2...2)
        return value.formatted(.currency(code: code).presentation(.narrow).precision(.fractionLength(range))
            .sign(strategy: isSigned ? .always(showZero: false) : .automatic))
    }
    /// 1.01T, 15.4B. For market sizes, where the exact figure means nothing.
    static func compact(_ value: Decimal, code: String) -> String {
        value.formatted(.currency(code: code).presentation(.narrow).notation(.compactName).precision(.significantDigits(1...4)))
    }
    static func quantity(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(0...8)))
    }
    static func rate(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(2...4)))
    }
    static func percent(_ value: Decimal) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
    }
    static func percentSigned(_ value: Decimal) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)))
    }
    static func age(_ date: Date, now: Date = .now) -> String {
        now.timeIntervalSince(date) < 60 ? "just now" : date.formatted(.relative(presentation: .named))
    }

    /// Plain digits for pre-filling an editable field.
    static func editable(_ value: Decimal) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...18)))
    }

    /// Half-typed digits with grouping, keeping a trailing separator or zeros: "1250." becomes "1,250."
    static func typed(_ text: String, locale: Locale = .current) -> String {
        let separator = locale.decimalSeparator ?? "."
        let parts = text.components(separatedBy: separator)
        guard let whole = Decimal(string: parts[0].isEmpty ? "0" : parts[0], locale: Locale(identifier: "en_US_POSIX")) else { return text }
        return ([whole.formatted(.number.precision(.fractionLength(0)).locale(locale))] + parts.dropFirst()).joined(separator: separator)
    }

    /// Reads what someone typed or pasted. Returns nil unless the whole string is a number.
    static func parse(_ text: String, locale: Locale = .current) -> Decimal? {
        let decimalSeparator = locale.decimalSeparator ?? "."
        let grouping = locale.groupingSeparator ?? ","
        var cleaned = text.trimmed
        cleaned.unicodeScalars.removeAll { $0.properties.generalCategory == .currencySymbol }
        for symbol in [" ", "\u{00a0}", "\u{202f}", grouping] { cleaned = cleaned.replacingOccurrences(of: symbol, with: "") }
        cleaned = cleaned.replacingOccurrences(of: decimalSeparator, with: ".")
        guard cleaned.wholeMatch(of: /-?(\d+(\.\d*)?|\.\d+)/) != nil else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }
}
