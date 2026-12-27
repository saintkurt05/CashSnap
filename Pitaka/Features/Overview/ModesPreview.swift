import SwiftUI

/// One screen three times, side by side: light, dark, and light with privacy on. For previews.
struct ModesPreview<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            content().environment(\.colorScheme, .light)
            content().environment(\.colorScheme, .dark)
            content().environment(\.colorScheme, .light).environment(\.isPrivacyModeEnabled, true)
        }
    }
}
