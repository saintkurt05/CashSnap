import SwiftUI

// Everything that differs between iPhone and Mac, so screens don't have to ask which one they are on.
// `MacCompatibility.swift` gives the Mac the iPhone-only modifiers the screens use.

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#endif

enum Platform {
    #if os(macOS)
    static let isMac = true
    /// For copy such as "Your ledger stays on this iPhone".
    static let deviceKind = "Mac"
    /// A pointer needs no more than the row's own height.
    static let rowHeight: CGFloat = 20
    #else
    static let isMac = false
    static let deviceKind = "iPhone"
    /// With a row's own padding, the smallest comfortable touch target.
    static let rowHeight: CGFloat = 30
    #endif

    /// For a view about to leave the screen, which would take its `sensoryFeedback` trigger with it.
    /// Silent on the Mac.
    @MainActor static func playSuccess() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    @MainActor static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// Where notifications are allowed again after being turned off.
    @MainActor static var notificationSettingsURL: URL? {
        #if os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #else
        URL(string: UIApplication.openNotificationSettingsURLString)
        #endif
    }

    /// On the Mac, switching the screen would close its sheet and lose what was typed. Tabs on iPhone keep theirs.
    @MainActor static var hasOpenSheet: Bool {
        #if os(macOS)
        NSApplication.shared.windows.contains { $0.attachedSheet != nil }
        #else
        false
        #endif
    }

    static func hasSymbol(_ name: String) -> Bool {
        #if os(macOS)
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #else
        UIImage(systemName: name) != nil
        #endif
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

extension PlatformColor {
    /// One color by day, another by night.
    static func adaptive(light: PlatformColor, dark: PlatformColor) -> PlatformColor {
        #if os(macOS)
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        #endif
    }

    /// Two sRGB hex values, one per appearance.
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> PlatformColor {
        func color(_ hex: UInt32) -> PlatformColor {
            PlatformColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return adaptive(light: color(light), dark: color(dark))
    }

    /// The color as drawn in one appearance.
    func resolved(isDark: Bool) -> PlatformColor {
        #if os(macOS)
        var found = self
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { found = NSColor(cgColor: cgColor) ?? self }
        return found
        #else
        return resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
        #endif
    }
}

extension PlatformImage {
    /// The catalog's light or dark version.
    static func named(_ name: String, isDark: Bool) -> PlatformImage? {
        #if os(macOS)
        NSImage(named: name)
        #else
        UIImage(named: name, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
        #endif
    }

    /// Draws into a bitmap. Works away from the main thread.
    func draw(filling rect: CGRect, of context: CGContext, isDark: Bool) {
        #if os(macOS)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { draw(in: rect) }
        #else
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        draw(in: rect)
        #endif
    }
}

extension View {
    /// For a button that is a whole row. The Mac would draw a button's box inside the row.
    func rowButtonStyle() -> some View {
        #if os(macOS)
        buttonStyle(.plain)
        #else
        self
        #endif
    }

    /// Mac sheets shrink to their content, and a list has no size of its own.
    func sheetSize(width: CGFloat = 480, height: CGFloat = 600) -> some View {
        #if os(macOS)
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        self
        #endif
    }
}

/// Grouped rows: a `List` on iPhone, and on the Mac the grouped form that System Settings uses.
struct GroupedList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        Form { content }.formStyle(.grouped)
        #else
        List { content }
        #endif
    }
}
