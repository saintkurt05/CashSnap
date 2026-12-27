import Foundation
import Testing
@testable import Pitaka

/// Answers in order, and can pause so a test can act mid-check.
private actor FakeAuthenticator: Authenticating {
    private var outcomes: [AuthenticationOutcome]
    private(set) var requests = 0
    private let pause: (@Sendable () async -> Void)?

    init(_ outcomes: [AuthenticationOutcome], pause: (@Sendable () async -> Void)? = nil) { self.outcomes = outcomes; self.pause = pause }
    func authenticate(reason: String) async -> AuthenticationOutcome {
        requests += 1
        await pause?()
        return outcomes.isEmpty ? .cancelled : outcomes.removeFirst()
    }
}

@MainActor
@Suite struct AppLockTests {
    private func defaults(enabled: Bool) -> UserDefaults {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(enabled, forKey: AppLock.storageKey)
        return defaults
    }

    @Test func staysOutOfTheWayWhenOff() async {
        let face = FakeAuthenticator([])
        let lock = AppLock(authenticator: face, defaults: defaults(enabled: false))
        await lock.didBecomeActive()
        lock.willResignActive()
        lock.didEnterBackground()
        #expect(!lock.isCovered && !lock.isLocked)
        #expect(await face.requests == 0)
    }

    @Test func locksOnLaunchCoversTheAppSwitcherAndRelocksInTheBackground() async {
        let lock = AppLock(authenticator: FakeAuthenticator([.success, .success]), defaults: defaults(enabled: true))
        #expect(lock.isCovered)
        await lock.didBecomeActive()
        #expect(!lock.isCovered)
        lock.willResignActive()
        #expect(lock.isCovered && !lock.isLocked)
        await lock.didBecomeActive()
        #expect(!lock.isCovered)
        lock.didEnterBackground()
        #expect(lock.isLocked)
        await lock.didBecomeActive()
        #expect(!lock.isCovered)
    }

    @Test func cancellingAsksOnceThenWaitsForTheButton() async {
        let face = FakeAuthenticator([.cancelled, .failed("No match"), .success])
        let lock = AppLock(authenticator: face, defaults: defaults(enabled: true))
        await lock.didBecomeActive()
        lock.willResignActive() // The Face ID dialog itself does this.
        await lock.didBecomeActive()
        #expect(await face.requests == 1)
        #expect(lock.isLocked)
        await lock.unlock()
        #expect(lock.isLocked && lock.message == "No match")
        await lock.unlock()
        #expect(!lock.isLocked && lock.message == nil)
    }

    @Test func aCheckThatFinishesAfterLeavingDoesNotUnlock() async {
        let box = LockBox()
        let face = FakeAuthenticator([.success, .success]) { await box.leaveOnce() }
        let lock = AppLock(authenticator: face, defaults: defaults(enabled: true))
        box.lock = lock
        await lock.didBecomeActive()
        #expect(lock.isLocked)
        await lock.didBecomeActive()
        #expect(!lock.isLocked)
    }

    @Test func switchingNeedsAPassAndAMissingPasscodeNeverTrapsTheOwner() async {
        let store = defaults(enabled: false)
        let lock = AppLock(authenticator: FakeAuthenticator([.noPasscode, .cancelled, .success, .cancelled, .success]), defaults: store)
        await lock.setEnabled(true)
        #expect(!lock.isEnabled && lock.message != nil)
        await lock.setEnabled(true)
        #expect(!lock.isEnabled && lock.message == nil)
        await lock.setEnabled(true)
        #expect(lock.isEnabled && !lock.isCovered && store.bool(forKey: AppLock.storageKey))
        await lock.setEnabled(false)
        #expect(lock.isEnabled)
        await lock.setEnabled(false)
        #expect(!lock.isEnabled && !store.bool(forKey: AppLock.storageKey))

        let removed = AppLock(authenticator: FakeAuthenticator([.noPasscode]), defaults: defaults(enabled: true))
        await removed.didBecomeActive()
        #expect(!removed.isCovered && !removed.isEnabled)
    }
}

@MainActor private final class LockBox {
    var lock: AppLock?
    private var hasLeft = false
    func leaveOnce() {
        guard !hasLeft else { return }
        hasLeft = true
        lock?.didEnterBackground()
    }
}
