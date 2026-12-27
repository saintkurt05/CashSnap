import SwiftUI
import UIKit

/// Every color outside the account cards. Accents come from Philippine banknotes: ₱1000 blue,
/// ₱200 green, ₱100 violet. `ThemeTests` checks text at 4.5:1 on each surface, light and dark.
enum AppTheme {
    // MARK: Surfaces

    /// Behind everything: warm off-white by day, charcoal by night.
    static let canvas = Color(canvasUI)
    /// Rows, cards and keys that sit on the canvas.
    static let surface = Color(surfaceUI)
    /// A pressed key, a disabled button, an icon tile: one step away from `surface`.
    static let fill = Color(fillUI)
    /// Behind a brand logo.
    static let plate = Color(plateUI)
    /// Swapped in when a logo would vanish on `plate` in the current appearance.
    static let plateInverse = Color(plateInverseUI)
    /// Thin edge around cards and plates. Carries separation in dark mode, where shadows don't show.
    static let hairline = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.07) })
    static let shadow = Color(UIColor { $0.userInterfaceStyle == .dark ? .clear : UIColor(red: 0.20, green: 0.16, blue: 0.10, alpha: 0.12) })

    static let canvasUI = UIColor.adaptive(0xF7F5F1, 0x111214)
    static let surfaceUI = UIColor.adaptive(0xFFFFFF, 0x1C1D20)
    static let fillUI = UIColor.adaptive(0xEAE7E1, 0x2C2E32)
    static let plateUI = UIColor.adaptive(0xFFFFFF, 0x2C2E32)
    static let plateInverseUI = UIColor.adaptive(0x2C2E32, 0xF4F2EE)

    // MARK: Text and actions

    static let ink = Color(inkUI)
    /// Secondary text. The system gray falls short of 4.5:1.
    static let muted = Color(mutedUI)
    /// Filled buttons. Dark enough in both appearances for `onAction`; the accent color is not.
    static let action = Color(actionUI)
    static let onAction = Color(UIColor.adaptive(0xFFFFFF, 0xFFFFFF))

    static let inkUI = UIColor.adaptive(0x1B1A18, 0xF3F2EF)
    static let mutedUI = UIColor.adaptive(0x5C5E66, 0xAEB0BA)
    static let actionUI = UIColor.adaptive(0x17549E, 0x296BBF)

    // MARK: Meaning

    static let gain = Color(gainUI)
    static let loss = Color(lossUI)
    static let caution = Color(cautionUI)

    static let gainUI = UIColor.adaptive(0x0A7345, 0x61D194)
    static let lossUI = UIColor.adaptive(0xBD2126, 0xFF8782)
    static let cautionUI = UIColor.adaptive(0x8F4F00, 0xFCBA59)
}

/// 4-point spacing scale.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

extension UIColor {
    /// Two sRGB hex values, one per appearance.
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }
}

extension View {
    /// Canvas behind a List, Form or ScrollView. Put `.themedRows()` on the list's content as well.
    func themedScreen() -> some View {
        scrollContentBackground(.hidden).background(AppTheme.canvas)
    }

    /// Row color for everything in a List or Form. A row that sets its own background keeps it.
    func themedRows() -> some View { listRowBackground(AppTheme.surface) }

    /// A free-standing card: soft shadow by day, hairline edge by night.
    func themedCard(cornerRadius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background { shape.fill(AppTheme.surface).shadow(color: AppTheme.shadow, radius: 8, y: 3) }
            .overlay { shape.strokeBorder(AppTheme.hairline, lineWidth: 0.5).allowsHitTesting(false) }
    }
}
