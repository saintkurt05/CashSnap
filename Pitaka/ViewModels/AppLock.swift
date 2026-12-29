import Foundation
import Observation

/// The optional Face ID lock. When on, the app locks on launch and whenever it leaves the screen.
@MainActor
@Observable
final class AppLock {
    static let storageKey = "isAppLockEnabled"

    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    private(set) var message: String?
    private(set) var isAuthenticating = false
    private var isOnScreen = true
    /// One automatic prompt per lock. Cancelling it leaves the Unlock button instead of asking in a loop.
    private var shouldPrompt: Bool
    private var lockCount = 0

    private let authenticator: any Authenticating
    private let defaults: UserDefaults

    init(authenticator: any Authenticating = DeviceAuthenticator(), defaults: UserDefaults = .standard) {
        self.authenticator = authenticator
        self.defaults = defaults
        let enabled = defaults.bool(forKey: Self.storageKey)
        isEnabled = enabled
        isLocked = enabled
        shouldPrompt = enabled
    }

    /// Also true while the app is merely inactive, so the app switcher never shows balances.
    var isCovered: Bool { isEnabled && (isLocked || !isOnScreen) }

    func didBecomeActive() async {
        isOnScreen = true
        if isLocked, shouldPrompt { await unlock() }
    }

    func willResignActive() { isOnScreen = false }

    func didEnterBackground() {
        isOnScreen = false
        guard isEnabled else { return }
        isLocked = true
        shouldPrompt = true
        message = nil
        lockCount += 1
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        shouldPrompt = false
        let attempt = lockCount
        let outcome = await authenticate(reason: "Unlock your accounts and balances.")
        // Left the app mid-check: that answer belongs to the previous lock.
        guard attempt == lockCount else { return }
        switch outcome {
        case .success:
            isLocked = false
            message = nil
        case .noPasscode:
            // Removing the passcode takes the passcode, so this is the owner. Staying locked would
            // shut them out of their own ledger for good.
            store(false)
            isLocked = false
        case .cancelled: message = nil
        case let .failed(text): message = text
        }
    }

    /// Both directions need a successful check, so nobody else can switch the lock off.
    func setEnabled(_ enabled: Bool) async {
        guard enabled != isEnabled, !isAuthenticating else { return }
        message = nil
        switch await authenticate(reason: enabled ? "Turn on the app lock." : "Turn off the app lock.") {
        case .success: store(enabled)
        case .noPasscode:
            if enabled { message = "Set a \(Platform.isMac ? "password" : "passcode") in the \(Platform.deviceKind)’s Settings first." } else { store(false) }
        case .cancelled: break
        case let .failed(text): message = text
        }
    }

    private func authenticate(reason: String) async -> AuthenticationOutcome {
        isAuthenticating = true
        defer { isAuthenticating = false }
        return await authenticator.authenticate(reason: reason)
    }

    private func store(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.storageKey)
    }
}
