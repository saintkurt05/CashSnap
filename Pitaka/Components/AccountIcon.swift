import SwiftUI

/// The institution's logo, or a system icon when it has none. Decorative: the name sits beside it.
struct AccountIcon: View {
    static let size: CGFloat = 32
    let logoName: String?
    let symbolName: String
    var side = Self.size
    var symbolColor = AppTheme.muted
    var symbolBackground = AppTheme.fill

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * 0.25, style: .continuous) }

    var body: some View {
        Group {
            if let logo = logoName, PlatformImage(named: logo) != nil {
                Image(logo).resizable().scaledToFill()
                    .background(.white)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.5) }
            } else {
                Image(systemName: symbolName).imageScale(.medium).foregroundStyle(symbolColor)
                    .frame(width: side, height: side)
                    .background(symbolBackground, in: shape)
            }
        }
        .frame(width: side, height: side)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityHidden(true)
    }
}
