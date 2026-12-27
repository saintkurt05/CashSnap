import SwiftUI
import UIKit

extension View {
    /// Covers this whole scene while `lock` is locked, including any open sheet.
    func lockCover(_ lock: AppLock, appearance: AppAppearance = .system) -> some View {
        opacity(lock.isCovered ? 0 : 1)
            .accessibilityHidden(lock.isCovered)
            .background { LockWindow(lock: lock, isCovered: lock.isCovered, appearance: appearance) }
    }
}

/// Sheets sit above any SwiftUI overlay, so the lock screen gets a window of its own.
private struct LockWindow: UIViewRepresentable {
    let lock: AppLock
    let isCovered: Bool
    let appearance: AppAppearance

    func makeUIView(context: Context) -> Anchor { Anchor(lock: lock) }
    func updateUIView(_ view: Anchor, context: Context) { view.setCovered(isCovered, appearance: appearance) }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.setCovered(false, appearance: .system) }

    final class Anchor: UIView {
        private let lock: AppLock
        private var cover: UIWindow?
        private var isCovered = false
        private var appearance = AppAppearance.system

        init(lock: AppLock) {
            self.lock = lock
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func setCovered(_ covered: Bool, appearance: AppAppearance) {
            isCovered = covered
            self.appearance = appearance
            apply()
        }

        private func apply() {
            if isCovered, cover == nil, let scene = window?.windowScene {
                let new = UIWindow(windowScene: scene)
                new.windowLevel = .alert + 1
                new.rootViewController = UIHostingController(rootView: LockScreen(lock: lock))
                new.accessibilityViewIsModal = true
                cover = new
            }
            // A window of its own doesn't inherit `preferredColorScheme`.
            cover?.overrideUserInterfaceStyle = UIUserInterfaceStyle(appearance.colorScheme)
            guard let cover, cover.isHidden == isCovered else { return }
            // The keyboard would otherwise stay above the cover.
            if isCovered { window?.windowScene?.windows.forEach { $0.endEditing(true) } }
            cover.isHidden = !isCovered
        }
    }
}

struct LockScreen: View {
    let lock: AppLock
    private let method = DeviceAuthenticator.methodName

    var body: some View {
        VStack(spacing: Space.l) {
            Spacer()
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
            Text("Pitaka is locked").font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            if let message = lock.message {
                Text(message).font(.subheadline).foregroundStyle(AppTheme.caution).multilineTextAlignment(.center)
            }
            Spacer()
            Button { Task { await lock.unlock() } } label: {
                Text("Unlock with \(method)").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(AppTheme.action).controlSize(.large)
            // Nothing to press while only the app switcher is showing.
            .opacity(lock.isLocked && !lock.isAuthenticating ? 1 : 0)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.canvas)
    }
}

#Preview { LockScreen(lock: AppLock()) }
