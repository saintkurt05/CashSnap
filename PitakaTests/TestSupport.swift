import SwiftUI
import UIKit

/// WCAG contrast ratio of two colors in one appearance.
func contrast(_ a: UIColor, _ b: UIColor, _ mode: UIUserInterfaceStyle) -> CGFloat {
    func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: mode)).getRed(&r, green: &g, blue: &b, alpha: nil)
        let l = [r, g, b].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
    let pair = [luminance(a), luminance(b)].sorted()
    return (pair[1] + 0.05) / (pair[0] + 0.05)
}
