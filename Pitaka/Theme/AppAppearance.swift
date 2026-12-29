import SwiftUI

/// Light, dark, or whatever the iPhone is set to.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "appAppearance"

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbolName: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
    /// Nil follows the iPhone.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// The System, Light, Dark choice. Works as a segmented control or inside a menu.
struct AppearancePicker: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(AppAppearance.allCases) { Label($0.title, systemImage: $0.symbolName).tag($0) }
        }
    }
}

#if os(macOS)
extension View {
    /// Applies the choice to the whole app, sheets and menus included.
    func windowAppearance(_ appearance: AppAppearance) -> some View {
        onChange(of: appearance, initial: true) { _, new in
            NSApplication.shared.appearance = switch new {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }
}
#else
extension UIUserInterfaceStyle {
    init(_ scheme: ColorScheme?) {
        self = switch scheme {
        case .light: .light
        case .dark: .dark
        default: .unspecified
        }
    }
}

extension View {
    /// Applies the choice to the whole window. `preferredColorScheme` leaves a sheet that is already
    /// open stuck in dark after a switch back to Light or System.
    func windowAppearance(_ appearance: AppAppearance) -> some View {
        background { WindowAppearance(style: UIUserInterfaceStyle(appearance.colorScheme)) }
    }
}

private struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.style = style }

    final class Anchor: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { window?.overrideUserInterfaceStyle = style } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}
#endif
