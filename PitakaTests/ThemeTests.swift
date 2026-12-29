import SwiftData
import SwiftUI
import Testing
@testable import Pitaka

@MainActor
@Suite struct ThemeTests {
    @Test(arguments: [UIUserInterfaceStyle.light, .dark]) func textIsReadableOnEverySurface(mode: UIUserInterfaceStyle) {
        let texts = [("ink", AppTheme.inkUI), ("muted", AppTheme.mutedUI), ("gain", AppTheme.gainUI), ("loss", AppTheme.lossUI),
                     ("caution", AppTheme.cautionUI), ("accent", UIColor(named: "AccentColor")!)]
        for (name, text) in texts {
            for (place, surface) in [("canvas", AppTheme.canvasUI), ("surface", AppTheme.surfaceUI), ("fill", AppTheme.fillUI)] {
                let ratio = contrast(text, surface, mode)
                #expect(ratio >= 4.5, "\(name) on \(place) is \(ratio)")
            }
        }
        #expect(contrast(AppTheme.inkUI, AppTheme.raisedUI, mode) >= 4.5)
        for fill in [AppTheme.actionUI, AppTheme.gainFillUI, AppTheme.lossFillUI] { #expect(contrast(.white, fill, mode) >= 4.5) }
        // Rows must stand apart from the canvas, and the filled button from both.
        #expect(contrast(AppTheme.surfaceUI, AppTheme.canvasUI, mode) >= 1.07)
        #expect(contrast(AppTheme.actionUI, AppTheme.surfaceUI, mode) >= 3)
    }

    @Test func appearanceMapsToAColorScheme() {
        #expect(AppAppearance.allCases.map(\.colorScheme) == [nil, .light, .dark])
        #expect(AppAppearance.storageKey == "appAppearance" && AppAppearance.dark.rawValue == "dark")
    }

    @Test func badgeFallsBackFromLogoToSymbolToInitials() {
        var badge = BillBadge(name: "Netflix Family", category: .subscription)
        #expect(badge.symbolName == nil && badge.monogram == "NF")
        badge.category = .rent
        #expect(badge.symbolName == "house")
        badge.chosenSymbolName = "tv"
        #expect(badge.symbolName == "tv")
        #expect(BillBadge(name: "123", category: .subscription).symbolName == "play.rectangle")
        for logo in AppDefaults.billLogos.map(\.assetName) + AppDefaults.bills.compactMap(\.logo) { #expect(UIImage(named: logo) != nil, "\(logo) is missing") }
    }

    @Test func olderBillsGetTheirLogoOnce() throws {
        // Held for the whole test: a context outliving its container crashes.
        let container = try AppStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let defaults = try #require(UserDefaults(suiteName: "ThemeTests")); defaults.removePersistentDomain(forName: "ThemeTests")
        try SeedData.installIfNeeded(in: context)
        let seeded = try context.fetch(FetchDescriptor<RecurringBill>())
        seeded.forEach { $0.logoAssetName = nil }
        try SeedData.addMissingLogos(in: context, defaults: defaults)
        for bill in seeded { #expect(bill.logoAssetName == AppDefaults.bills.first { $0.name == bill.name }?.logo) }
        // A logo removed later stays removed.
        seeded.first?.logoAssetName = nil
        try SeedData.addMissingLogos(in: context, defaults: defaults)
        #expect(seeded.first?.logoAssetName == nil)
    }
}
