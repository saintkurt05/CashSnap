import SwiftUI

extension View {
    /// Covers this whole scene while `lock` is locked, including any open sheet.
    func lockCover(_ lock: AppLock, appearance: AppAppearance = .system) -> some View {
        opacity(lock.isCovered ? 0 : 1)
            .accessibilityHidden(lock.isCovered)
            .background { LockWindow(lock: lock, isCovered: lock.isCovered, appearance: appearance) }
    }
}

#if os(macOS)
/// A window of its own, laid over the main one: an open sheet sits above anything drawn in it, and takes its clicks.
private struct LockWindow: NSViewRepresentable {
    let lock: AppLock
    let isCovered: Bool
    let appearance: AppAppearance

    func makeNSView(context: Context) -> Anchor { Anchor(lock: lock) }
    func updateNSView(_ view: Anchor, context: Context) { view.isCovered = isCovered }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.isCovered = false }

    final class Cover: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    final class Anchor: NSView {
        private let lock: AppLock
        private var cover: Cover?
        private var resizing: Task<Void, Never>?
        var isCovered = false { didSet { if isCovered != oldValue { apply() } } }

        init(lock: AppLock) {
            self.lock = lock
            super.init(frame: .zero)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            guard isCovered, let window else {
                resizing?.cancel()
                if let cover { window?.removeChildWindow(cover); cover.orderOut(nil) }
                cover = nil
                window?.sheets.forEach { $0.alphaValue = 1 }
                return
            }
            guard cover == nil else { return }
            let new = Cover(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
            new.isReleasedWhenClosed = false
            new.isOpaque = false
            new.backgroundColor = .clear
            // Rounded like the window underneath.
            new.contentView = NSHostingView(rootView: LockScreen(lock: lock).clipShape(.rect(cornerRadius: 16)))
            new.setAccessibilityModal(true)
            window.sheets.forEach { $0.alphaValue = 0 }
            window.addChildWindow(new, ordered: .above)
            new.makeKeyAndOrderFront(nil)
            cover = new
            resizing = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.didResizeNotification, object: window).map({ _ in () }) {
                    guard let self, let window = self.window else { return }
                    self.cover?.setFrame(window.frame, display: true)
                }
            }
        }
    }
}
#else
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
                // On a cold launch this window hides the main one, so it plays the splash too.
                new.windowLevel = .alert + 1
                new.rootViewController = UIHostingController(rootView: LockScreen(lock: lock).launchSplash())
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
#endif

struct LockScreen: View {
    let lock: AppLock
    private let method = DeviceAuthenticator.methodName

    var body: some View {
        VStack(spacing: Space.l) {
            Spacer()
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
            Text("CashSnap is locked").font(.title2.weight(.semibold)).multilineTextAlignment(.center)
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
