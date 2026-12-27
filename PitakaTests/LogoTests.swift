import SwiftData
import SwiftUI
import Testing
@testable import Pitaka

@MainActor
@Suite struct LogoTests {
    /// A ring on a transparent ground, or on `ground`.
    private func mark(_ color: UIColor, on ground: UIColor? = nil, size: CGSize = CGSize(width: 90, height: 90)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            if let ground { ground.setFill(); context.fill(CGRect(origin: .zero, size: size)) }
            color.setStroke()
            context.cgContext.setLineWidth(14)
            context.cgContext.strokeEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 12))
        }
    }
    private func needsInverse(_ source: LogoSource) async throws -> [Bool] {
        [try #require(await LogoArt.load(.init(source: source, isDark: false))).needsInverse,
         try #require(await LogoArt.load(.init(source: source, isDark: true))).needsInverse]
    }

    @Test func logosThatWouldVanishGetTheInversePlate() async throws {
        func plates(_ image: UIImage) async throws -> [Bool] { try await needsInverse(.photo(try #require(image.pngData()))) }
        #expect(try await plates(mark(.black)) == [false, true])
        #expect(try await plates(mark(.white)) == [true, false])
        #expect(try await plates(mark(.systemRed)) == [false, false])
        // Its own background keeps it readable anywhere.
        #expect(try await plates(mark(.black, on: .white)) == [false, false])
        #expect(try await plates(mark(.white, on: .black)) == [false, false])
    }

    @Test func bundledLogosReadOnTheNormalPlate() async throws {
        for logo in AppDefaults.billLogos { #expect(try await needsInverse(.asset(logo.assetName)) == [false, false], "\(logo.name)") }
    }

    @Test func everyShapeFitsInsideThePlateWithEvenWeight() {
        for (width, height) in [(256.0, 256.0), (256, 178), (256, 164), (100, 256), (800, 100), (3, 3)] {
            let size = LogoArt.fittedSize(of: CGSize(width: width, height: height), side: 40)
            #expect(max(size.width, size.height) <= 30 && abs(size.width / size.height - width / height) < 0.01)
            if max(width, height) / min(width, height) < 1.5 { #expect(abs((size.width * size.height).squareRoot() - 24) < 0.01) }
        }
        #expect(LogoArt.fittedSize(of: .zero, side: 40).width == 24)
    }

    @Test func importsShrinkAndKeepTransparency() async throws {
        func pixels(_ image: UIImage) async throws -> CGImage {
            let data = try await LogoArt.prepareImport(try #require(image.pngData()))
            #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
            return try #require(UIImage(data: data)?.cgImage)
        }
        let wide = try await pixels(mark(.black, size: CGSize(width: 1200, height: 600)))
        #expect(wide.width == 256 && wide.height == 128)
        #expect(![.none, .noneSkipFirst, .noneSkipLast].contains(wide.alphaInfo))
        let small = try await pixels(mark(.black, size: CGSize(width: 60, height: 40)))
        #expect(small.width == 60 && small.height == 40)
        await #expect(throws: LogoArt.ImportError.self) { try await LogoArt.prepareImport(Data("not a picture".utf8)) }
    }

    @Test func badgeSourcePrefersThePhotoAndSkipsWhatIsMissing() async throws {
        let photo = try #require(mark(.black).pngData()), asset = try #require(AppDefaults.billLogos.first).assetName
        var badge = BillBadge(name: "X", logoAssetName: asset, logoImageData: photo, category: .subscription)
        #expect(LogoSource(badge, in: .light) == .photo(photo))
        let broken = Data([1, 2, 3])
        badge.logoImageData = broken
        await LogoArt.measure(.init(source: .photo(broken), isDark: false))
        #expect(LogoSource(badge, in: .light) == .asset(asset))
        badge.logoAssetName = "not-in-the-catalog"
        #expect(LogoSource(badge, in: .light) == nil)
        badge.chosenSymbolName = "not.a.symbol"
        #expect(badge.drawableSymbolName == nil && badge.monogram == "X")
    }

    @Test func editorSelectionsGoThroughTheDraft() async throws {
        let f = try Fixture()
        let editor = BillEditorModel()
        editor.draft.name = "Netflix"; editor.amountText = "549"
        #expect(editor.logo == .automatic && editor.badge.symbolName == nil)

        let asset = try #require(AppDefaults.billLogos.first).assetName
        editor.logo = .asset(asset)
        #expect(editor.draft.logoAssetName == asset)
        editor.logo = .symbol("tv")
        #expect(editor.draft.logoAssetName == nil && editor.draft.symbolName == "tv")

        // A bad file changes nothing.
        await editor.importLogo { Data([0]) }
        #expect(editor.logo == .symbol("tv") && editor.logoError != nil && !editor.isImportingLogo)
        let picture = mark(.black).pngData()
        await editor.importLogo { picture }
        #expect(editor.logo == .photo && editor.logoError == nil && editor.draft.symbolName == BillBadge.automaticSymbol)

        // Trying something else keeps the photo at hand until it is removed.
        editor.logo = .automatic
        #expect(editor.draft.logoImageData == nil && editor.logoChoices.contains(.photo))
        editor.logo = .photo
        #expect(editor.save(with: f.ledger))
        let bill = try #require(try f.context.fetch(FetchDescriptor<RecurringBill>()).first)
        #expect(bill.logoImageData != nil)

        let again = BillEditorModel(bill)
        #expect(again.logo == .photo)
        again.removeImportedLogo()
        #expect(again.logo == .automatic && again.save(with: f.ledger) && bill.logoImageData == nil)

        // A symbol the strip doesn't offer still shows as selected.
        again.draft.symbolName = "star"
        #expect(again.logoChoices.contains(.symbol("star")))
        for (name, _) in BillEditorModel.symbols { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }
}
