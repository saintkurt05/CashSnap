import SwiftUI

extension EnvironmentValues {
    /// Hides every balance below this point. The app sets it once, at the root.
    @Entry var isPrivacyModeEnabled = false
    /// The edge amounts line up on. Rows set it, so hidden bars line up the same way.
    @Entry var amountEdge = HorizontalAlignment.leading
}

@MainActor
enum PrivacyMode {
    nonisolated static let storageKey = "isPrivacyModeEnabled"

    private static var isAsking = false

    /// Hiding is instant. On the Mac, whose screen others can often see, showing takes Touch ID or the password.
    static func set(_ isOn: Bool, authenticator: any Authenticating = DeviceAuthenticator(), defaults: UserDefaults = AppConfiguration.defaults) async {
        if !isOn, Platform.isMac {
            guard !isAsking else { return }
            isAsking = true
            defer { isAsking = false }
            switch await authenticator.authenticate(reason: "show your balances") {
            case .success, .noPasscode: break
            case .cancelled, .failed: return
            }
        }
        defaults.set(isOn, forKey: storageKey)
    }
}

/// Swaps an amount for a bar. The text keeps its space, so nothing moves, and the bar has a
/// fixed width, so it doesn't hint at how large the amount is.
private struct PrivacyMask: ViewModifier {
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.amountEdge) private var edge
    let width: CGFloat
    let color: Color

    func body(content: Content) -> some View {
        content
            .blur(radius: isHidden ? 8 : 0)
            .opacity(isHidden ? 0 : 1)
            .accessibilityHidden(isHidden)
            .overlay {
                GeometryReader { proxy in
                    Capsule().fill(color.opacity(0.22))
                        .frame(width: width, height: proxy.size.height * 0.6)
                        // May run past a short amount. Shrinking to fit would give its length away.
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: Alignment(horizontal: edge, vertical: .center))
                }
                .opacity(isHidden ? 1 : 0)
                .accessibilityElement()
                .accessibilityLabel("Amount hidden")
                .accessibilityHidden(!isHidden)
            }
            .animation(.smooth(duration: 0.3), value: isHidden)
    }
}

extension View {
    func privacyMasked(width: CGFloat = 72, color: Color = .primary) -> some View {
        modifier(PrivacyMask(width: width, color: color))
    }
}

/// The eye button. Every tab's navigation bar has one.
struct PrivacyButton: View {
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false

    var body: some View {
        Button(isPrivate ? "Show balances" : "Hide balances", systemImage: isPrivate ? "eye.slash" : "eye") { Task { await PrivacyMode.set(!isPrivate) } }
            .contentTransition(.symbolEffect(.replace))
            .sensoryFeedback(.selection, trigger: isPrivate)
    }
}
