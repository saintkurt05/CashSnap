import Foundation
import SwiftUI

// The screen, the connection and the merge only know each other through these.

/// Reads the ledger into an envelope and merges one back in. Knows nothing about networking.
protocol SyncMerging: Sendable {
    /// Everything on this device, ready to send.
    func makeEnvelope(lastKnownPeerSyncAt: Date?) async throws -> SyncEnvelope

    /// Checks the envelope, backs up, then merges in one save. On any error, nothing has changed.
    ///
    /// Throws `SyncError.separateLedgers` when both sides have entries in unrelated ledgers and `choice` is nil.
    /// If one side is untouched, it takes the other's ledger without asking.
    func merge(_ envelope: SyncEnvelope, choice: LedgerChoice?) async throws -> SyncMergeReport

    /// When the newest pre-sync backup was made. Nil without one.
    func latestBackupDate() async -> Date?
    /// Puts the ledger back as it was before the last sync. The next sync asks which ledger to keep.
    func restoreLatestBackup() async throws
    /// When the ledger that made way for the other device's was put aside. Nil if none was.
    func givenUpLedgerDate() async -> Date?
    /// Puts that ledger back, however many syncs ago it was.
    func restoreGivenUpLedger() async throws
    /// Removes every pre-sync backup. Part of erasing the ledger.
    func deleteBackups() async
}

/// Finds, pairs and syncs with nearby devices. The implementation is `@Observable`.
@MainActor
protocol PeerSyncTransporting: AnyObject {
    var state: PeerSyncState { get }
    var nearby: [NearbyPeer] { get }
    var trusted: [TrustedPeer] { get }
    /// Stay findable while CashSnap is open, not only while the sync screen is.
    var staysReady: Bool { get set }

    /// Start looking. Safe to call repeatedly. Balanced by `stop()`.
    func start()
    /// Stop looking, unless `staysReady`.
    func stop()
    /// The app left the screen, or came back.
    func setActive(_ isActive: Bool)

    /// Starts pairing with a new device, or a sync with a trusted one.
    func connect(to peerID: String)
    /// Syncs with the first trusted device in range, or as soon as one appears.
    func syncNow()
    /// The answer to "do the codes match?".
    func confirmPairing(_ matches: Bool)
    /// The answer to `.choosingLedger`, seen from this device.
    func choose(_ choice: LedgerChoice)
    /// Abandons whatever is under way and goes back to searching.
    func cancel()
    /// Forgets a device at once, and its key. It must pair again.
    func revoke(_ peerID: String)
}

extension PeerSyncTransporting {
    /// The last sync with any device.
    var lastSync: (date: Date, peerName: String)? {
        trusted.compactMap { peer in peer.lastSyncedAt.map { ($0, peer.name) } }.max { $0.0 < $1.0 }.map { (date: $0.0, peerName: $0.1) }
    }
}

extension EnvironmentValues {
    /// Nil in previews that don't set one.
    @Entry var peerSync: (any PeerSyncTransporting)?
    @Entry var syncMerging: (any SyncMerging)?
}
