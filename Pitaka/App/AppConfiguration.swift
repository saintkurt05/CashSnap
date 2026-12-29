import Foundation

/// Launch-time switches. The arguments are listed, switched off, in the shared scheme.
enum AppConfiguration {
    /// `-screenshot-demo`: like the two below together, with fixed figures and its own settings. See `ScreenshotDemo`.
    static let isScreenshotDemo = ProcessInfo.processInfo.arguments.contains("-screenshot-demo")
    /// `-UseSampleData`: in-memory store with invented activity. Never opens the real ledger.
    static let usesSampleData = isScreenshotDemo || ProcessInfo.processInfo.arguments.contains("-UseSampleData")
    /// `-OfflinePrices`: fixed sample prices, no network.
    static let usesOfflinePrices = ProcessInfo.processInfo.arguments.contains("-OfflinePrices")

    /// The person's settings. The demo starts with none and never touches theirs.
    static var defaults: UserDefaults {
        guard isScreenshotDemo, let demo = UserDefaults(suiteName: ScreenshotDemo.settingsSuite) else { return .standard }
        _ = clearedDemo
        return demo
    }
    /// Once per launch.
    private static let clearedDemo: Void = UserDefaults().removePersistentDomain(forName: ScreenshotDemo.settingsSuite)

    /// Optional, from Config/Secrets.xcconfig by way of Info.plist. The placeholder counts as no key.
    static var coinGeckoKey: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "CoinGeckoDemoAPIKey") as? String
        return value.flatMap { $0.trimmed.isEmpty || $0.hasPrefix("your_") ? nil : $0.trimmed }
    }

    static func makePriceService() -> any CryptoPriceService {
        if isScreenshotDemo { return ScreenshotDemoPrices() }
        return usesOfflinePrices ? MockCryptoPriceService() : LiveCryptoPriceService(apiKey: coinGeckoKey, cacheDirectory: .cachesDirectory.appending(path: "Charts"))
    }

    /// Helps the brain dump with words its rules don't know. Return your own `EntrySuggesting` type here, or nil for
    /// rules only. Anything that isn't on the device sends people's notes and bank alerts away, so ask them first.
    static func makeLanguageModel() -> (any EntrySuggesting)? {
        // Absent on iPhones without Apple Intelligence, where the rules answer on their own.
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) { return AppleLanguageModel() }
        #endif
        return nil
    }
}
