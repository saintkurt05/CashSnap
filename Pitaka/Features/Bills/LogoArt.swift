import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Where a bill's logo comes from: an imported picture first, then the asset catalog.
enum LogoSource: Hashable, Sendable {
    case photo(Data), asset(String)

    /// Nil when the badge has no usable logo and falls back to a symbol or initials.
    @MainActor
    init?(_ badge: BillBadge, in scheme: ColorScheme) {
        if let data = badge.logoImageData, !LogoArt.isUnreadable(.init(source: .photo(data), isDark: scheme == .dark)) {
            self = .photo(data)
        } else if let name = badge.logoAssetName, UIImage(named: name) != nil {
            self = .asset(name)
        } else {
            return nil
        }
    }
}

/// A decoded logo, and whether it needs the inverse plate to be seen. Measured once, away from the
/// main thread, then remembered.
struct LogoArt: Sendable {
    struct Key: Hashable, Sendable {
        let source: LogoSource
        let isDark: Bool
    }

    let image: UIImage
    /// Has its own background, like an app icon.
    let isOpaque: Bool
    let needsInverse: Bool

    // MARK: Cache

    /// Nil inside means the file couldn't be read.
    @MainActor private static var measured: [Key: LogoArt?] = [:]

    @MainActor static func cached(_ key: Key) -> LogoArt? { measured[key] ?? nil }
    @MainActor static func isMeasured(_ key: Key) -> Bool { measured[key] != nil }
    @MainActor static func isUnreadable(_ key: Key) -> Bool { if case .some(.none) = measured[key] { true } else { false } }
    @MainActor static func measure(_ key: Key) async {
        let art = await load(key)
        measured.updateValue(art, forKey: key)
    }

    @concurrent static func load(_ key: Key) async -> LogoArt? {
        let traits = UITraitCollection(userInterfaceStyle: key.isDark ? .dark : .light)
        let found: UIImage? = switch key.source {
        case let .photo(data): UIImage(data: data)
        case let .asset(name): UIImage(named: name, in: .main, compatibleWith: traits)
        }
        guard let image = found, let ink = LogoInk(image) else { return nil }
        return LogoArt(image: image, isOpaque: ink.isOpaque,
                       needsInverse: ink.vanishes(on: AppTheme.plateUI.resolvedColor(with: traits), unlike: AppTheme.plateInverseUI.resolvedColor(with: traits)))
    }

    // MARK: Fit

    /// Gives wide, tall and square logos about the same area, so none looks heavier than the rest.
    static func fittedSize(of size: CGSize, side: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: side * 0.6, height: side * 0.6) }
        let evenArea = side * 0.6 / (size.width * size.height).squareRoot()
        let scale = min(evenArea, side * 0.74 / max(size.width, size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    // MARK: Import

    enum ImportError: LocalizedError {
        case unreadable
        var errorDescription: String? { "That picture couldn’t be read. Try another one, or a screenshot of the logo." }
    }

    static let largestSide = 256

    /// Scales a picture down to a small PNG. Transparency is kept; location and other metadata are not.
    @concurrent static func prepareImport(_ data: Data) async throws -> Data {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: largestSide]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw ImportError.unreadable }
        CGImageDestinationAddImage(destination, small, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImportError.unreadable }
        return output as Data
    }
}

/// The visible pixels of a logo, sampled small.
struct LogoInk {
    private static let grid = 48
    /// Below this WCAG ratio, a shape melts into what is behind it. Black on the dark plate is 1.5.
    private static let faintest = 1.75

    private var pixels: [(luminance: Double, alpha: Double)] = []
    let isOpaque: Bool

    /// Nil for a picture with nothing to see in it.
    init?(_ image: UIImage) {
        let side = Self.grid
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }
        for start in stride(from: 0, to: bytes.count, by: 4) where bytes[start + 3] > 12 {
            let alpha = Double(bytes[start + 3]) / 255
            func channel(_ offset: Int) -> Double { min(Double(bytes[start + offset]) / 255 / alpha, 1) }
            pixels.append((Self.luminance(channel(0), channel(1), channel(2)), alpha))
        }
        guard !pixels.isEmpty else { return nil }
        isOpaque = pixels.count == side * side && pixels.allSatisfy { $0.alpha > 0.98 }
    }

    /// True when the logo gets lost on `plate` and shows up better on `inverse`.
    func vanishes(on plate: UIColor, unlike inverse: UIColor) -> Bool {
        let visible = share(standingOutFrom: plate)
        // A picture with its own background only needs its mark to stand out from that background.
        return visible < (isOpaque ? 0.05 : 0.5) && share(standingOutFrom: inverse) > visible
    }

    private func share(standingOutFrom color: UIColor) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        let behind = Self.luminance(red, green, blue)
        let total = pixels.reduce(0) { $0 + $1.alpha }
        let seen = pixels.reduce(0) { sum, pixel in
            let ratio = (max(pixel.luminance, behind) + 0.05) / (min(pixel.luminance, behind) + 0.05)
            return ratio >= Self.faintest ? sum + pixel.alpha : sum
        }
        return seen / total
    }

    private static func luminance(_ red: Double, _ green: Double, _ blue: Double) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
