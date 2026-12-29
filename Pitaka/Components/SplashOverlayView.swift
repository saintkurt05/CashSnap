import SwiftUI

/// The first half second of a cold launch. It starts as an exact copy of the launch screen in Info.plist,
/// then dissolves into the app, which is already loaded underneath.
struct SplashOverlayView: View {
    /// Together under 0.65 seconds, so it never holds anyone up.
    static let settle: TimeInterval = 0.2
    static let reveal: TimeInterval = 0.35

    let onFinish: () -> Void
    @State private var scale: CGFloat = 1
    @State private var wordmark: Double = 0
    @State private var isLeaving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            Image("LaunchLogo")
                // Hangs below the logo, which has to stay where the launch screen put it.
                .overlay(alignment: .bottom) {
                    Text("CashSnap").font(.title3.weight(.semibold)).foregroundStyle(AppTheme.ink)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge).fixedSize()
                        .alignmentGuide(.bottom) { $0[.top] - Space.m }
                        .opacity(wordmark)
                }
                .scaleEffect(scale)
        }
        // The launch screen centers on the whole display, not on the safe area.
        .ignoresSafeArea()
        .opacity(isLeaving ? 0 : 1)
        .allowsHitTesting(!isLeaving)
        .accessibilityHidden(true)
        .task { await play() }
    }

    private func play() async {
        await firstScreenIsReady()
        if !reduceMotion {
            withAnimation(.spring(duration: Self.settle)) { (scale, wordmark) = (1.06, 1) }
            try? await Task.sleep(for: .seconds(Self.settle))
        }
        let leaving = reduceMotion ? Self.settle : Self.reveal
        withAnimation(.easeOut(duration: leaving)) {
            isLeaving = true
            if !reduceMotion { scale = 1.18 }
        }
        try? await Task.sleep(for: .seconds(leaving))
        onFinish()
    }

    /// Loading the first screen can hold up drawing, which would make the logo skip. Until frames arrive on time
    /// the splash stays still, looking just like the launch screen. Gives up after a third of a second.
    private func firstScreenIsReady() async {
        let clock = ContinuousClock()
        let start = clock.now
        var last = start
        var onTime = 0
        while onTime < 4, last - start < .seconds(0.33), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(16))
            onTime = clock.now - last < .milliseconds(32) ? onTime + 1 : 0
            last = clock.now
        }
    }
}

extension View {
    /// Plays the splash over this view, on a cold launch only. The Mac has no launch screen to continue from,
    /// and its window opens faster without one.
    func launchSplash() -> some View {
        #if os(iOS)
        modifier(LaunchSplash())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct LaunchSplash: ViewModifier {
    /// Stays false for the rest of the process, so neither a lock screen nor a new window plays it again.
    private static var isLaunching = true
    @State private var showSplash = isLaunching
    /// iOS draws the launch screen in the iPhone's appearance, whatever is chosen in Settings here.
    @State private var scheme: ColorScheme = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light

    func body(content: Content) -> some View {
        ZStack {
            content
            if showSplash {
                SplashOverlayView {
                    Self.isLaunching = false
                    showSplash = false
                }
                .environment(\.colorScheme, scheme)
            }
        }
    }
}
#endif

#Preview("Light") { SplashOverlayView {}.preferredColorScheme(.light) }
#Preview("Dark") { SplashOverlayView {}.preferredColorScheme(.dark) }
