import Foundation

/// SwiftData's SQLite store rounds `Decimal` attributes to roughly 15 significant digits,
/// which corrupts 18-decimal token quantities. Models therefore persist the exact digits as
/// text and expose `Decimal` properties, so callers never see anything but `Decimal`.
enum DecimalStorage {
    private static let locale = Locale(identifier: "en_US_POSIX")

    static func encode(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).description(withLocale: locale)
    }
    static func encode(_ value: Decimal?) -> String? { value.map { encode($0) } }

    static func decode(_ raw: String) -> Decimal { Decimal(string: raw, locale: locale) ?? 0 }
    static func decode(_ raw: String?) -> Decimal? { raw.flatMap { Decimal(string: $0, locale: locale) } }
}
