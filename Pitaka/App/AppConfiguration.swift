import Foundation

/// Launch-time switches. Both arguments are listed, switched off, in the shared scheme.
enum AppConfiguration {
    /// `-UseSampleData`: in-memory store with invented activity. Never opens the real ledger.
    static let usesSampleData = ProcessInfo.processInfo.arguments.contains("-UseSampleData")
    /// `-OfflinePrices`: fixed sample prices, no network.
    static let usesOfflinePrices = ProcessInfo.processInfo.arguments.contains("-OfflinePrices")

    /// Optional, from Config/Config.xcconfig by way of Info.plist.
    static var coinGeckoKey: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "CoinGeckoDemoAPIKey") as? String
        return value.flatMap { $0.trimmed.isEmpty ? nil : $0.trimmed }
    }

    static func makePriceService() -> any CryptoPriceService {
        usesOfflinePrices ? MockCryptoPriceService() : LiveCryptoPriceService(apiKey: coinGeckoKey)
    }

    /// Helps the brain dump with words its rules don't know. Return your own `EntrySuggesting` type here, or nil for
    /// rules only. Anything that isn't on the device sends people's notes and bank alerts away, so ask them first.
    static func makeLanguageModel() -> (any EntrySuggesting)? {
        if #available(iOS 26, *) { AppleLanguageModel() } else { nil }
    }
}
