import Testing
import UIKit
@testable import Pitaka

@MainActor
@Suite struct LaunchTests {
    @Test("The launch screen names a color and a logo that exist, at the size the splash draws")
    func launchScreen() throws {
        let screen = try #require(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        let color = try #require((screen["UIColorName"] as? String).flatMap { UIColor(named: $0) })
        let hex = [UIUserInterfaceStyle.light, .dark].map { style -> [Int] in
            var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b].map { Int(($0 * 255).rounded()) }
        }
        #expect(hex == [[0xFF, 0xFF, 0xFF], [0x0A, 0x0A, 0x0C]])
        let logo = try #require((screen["UIImageName"] as? String).flatMap { UIImage(named: $0) })
        #expect(logo.size == CGSize(width: 96, height: 96))
        // Sync still needs these.
        #expect((Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String])?.count == 2)
    }

    @Test func theSplashIsShort() { #expect(SplashOverlayView.settle + SplashOverlayView.reveal <= 0.65) }
}
