import SwiftUI

/// A bill's logo on a small plate. Without a logo it shows a symbol or the bill's initials.
/// Decorative: the bill's name always sits beside it.
struct SubscriptionLogoBadge: View {
    let badge: BillBadge
    var side: CGFloat = 40

    var body: some View {
        BadgePlate(badge: badge, side: side).dynamicTypeSize(...IconTile.largestType).accessibilityHidden(true)
    }
}

/// A plain symbol, the same size as a logo badge, so mixed lists line up.
struct IconTile: View {
    /// Icons stop growing here and leave the width to the text.
    static let largestType = DynamicTypeSize.xxLarge
    let symbolName: String
    var side: CGFloat = 40

    var body: some View { Tile(symbolName: symbolName, side: side).dynamicTypeSize(...Self.largestType).accessibilityHidden(true) }

    private struct Tile: View {
        let symbolName: String
        let side: CGFloat
        @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

        var body: some View {
            Image(systemName: symbolName).font(.system(size: side * scale * 0.42)).foregroundStyle(AppTheme.muted)
                .frame(width: side * scale, height: side * scale)
                .background(AppTheme.fill, in: .rect(cornerRadius: side * scale * BadgePlate.cornerRatio))
        }
    }
}

private struct BadgePlate: View {
    static let cornerRatio: CGFloat = 0.25

    let badge: BillBadge
    let side: CGFloat
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    /// Redraws once a logo has been measured.
    @State private var measuredCount = 0

    var body: some View {
        let _ = measuredCount
        let side = side * scale
        let shape = RoundedRectangle(cornerRadius: side * Self.cornerRatio, style: .continuous)
        let key = LogoSource(badge, in: scheme).map { LogoArt.Key(source: $0, isDark: scheme == .dark) }
        let art = key.flatMap { LogoArt.cached($0) }
        ZStack {
            // Keeps the plate, and the measuring task, in place while a photo loads.
            Color.clear
            if let key {
                logo(key.source, art: art, side: side)
            } else if let symbol = badge.drawableSymbolName {
                Image(systemName: symbol).font(.system(size: side * 0.42)).foregroundStyle(AppTheme.muted)
            } else {
                Text(badge.monogram).font(.system(size: side * 0.38, weight: .semibold, design: .rounded)).foregroundStyle(AppTheme.ink)
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, side * 0.1)
            }
        }
        .frame(width: side, height: side)
        .background(art?.needsInverse == true ? AppTheme.plateInverse : AppTheme.plate, in: shape)
        .overlay { shape.strokeBorder(AppTheme.hairline, lineWidth: 1) }
        .task(id: key) {
            guard let key, !LogoArt.isMeasured(key) else { return }
            await LogoArt.measure(key)
            measuredCount += 1
        }
    }

    @ViewBuilder private func logo(_ source: LogoSource, art: LogoArt?, side: CGFloat) -> some View {
        switch source {
        case let .asset(name):
            // Looked up by name, so a Dark variant in the catalog is picked up by itself.
            let size = LogoArt.fittedSize(of: PlatformImage(named: name)?.size ?? .zero, side: side)
            Image(name).renderingMode(.original).resizable().scaledToFit().frame(width: size.width, height: size.height)
        case .photo:
            if let art {
                let size = LogoArt.fittedSize(of: art.image.size, side: side)
                Image(platformImage: art.image).renderingMode(.original).resizable().scaledToFit().frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: art.isOpaque ? side * 0.1 : 0))
            }
        }
    }
}

extension View {
    /// Starts a list's divider at the row's text. Initials in a badge would otherwise pull it left.
    func rowSeparatorStartsHere() -> some View { alignmentGuide(.listRowSeparatorLeading) { $0[.leading] } }
}

extension BillBadge {
    /// `symbolName`, unless this iOS version doesn't have it.
    var drawableSymbolName: String? {
        guard let symbolName else { return nil }
        if Platform.hasSymbol(symbolName) { return symbolName }
        var automatic = self
        automatic.chosenSymbolName = Self.automaticSymbol
        return automatic.symbolName
    }
}

#if DEBUG && os(iOS)
/// Every kind of badge, for previews.
struct BadgeGallery: View {
    private static func mark(_ color: UIColor) -> Data? {
        UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).pngData { context in
            color.setStroke()
            context.cgContext.setLineWidth(22)
            context.cgContext.strokeEllipse(in: CGRect(x: 16, y: 16, width: 88, height: 88))
        }
    }

    private var badges: [(String, BillBadge)] {
        AppDefaults.billLogos.map { ($0.name, BillBadge(name: $0.name, logoAssetName: $0.assetName, category: .subscription)) } + [
            ("Category symbol", BillBadge(name: "Rent", category: .rent)),
            ("Chosen symbol", BillBadge(name: "Gym", chosenSymbolName: "dumbbell", category: .subscription)),
            ("Initials", BillBadge(name: "Netflix Family", category: .subscription)),
            ("One initial", BillBadge(name: "Notion", category: .subscription)),
            ("Black logo", BillBadge(name: "Black", logoImageData: Self.mark(.black), category: .subscription)),
            ("White logo", BillBadge(name: "White", logoImageData: Self.mark(.white), category: .subscription)),
            ("Unreadable file", BillBadge(name: "Broken File", logoImageData: Data([1, 2, 3]), category: .subscription)),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(badges, id: \.0) { name, badge in
                HStack(spacing: Space.m) {
                    SubscriptionLogoBadge(badge: badge)
                    SubscriptionLogoBadge(badge: badge, side: 44)
                    Text(name).foregroundStyle(AppTheme.ink)
                }
            }
        }
        .padding(Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(AppTheme.surface)
    }
}

#Preview("Badges, light and dark", traits: .fixedLayout(width: 640, height: 700)) {
    HStack(spacing: 0) {
        BadgeGallery().environment(\.colorScheme, .light)
        BadgeGallery().environment(\.colorScheme, .dark)
    }
}
#endif
