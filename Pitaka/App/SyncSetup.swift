import CryptoKit
import Foundation
import SwiftData
import Synchronization

/// Puts the merge and the connection together, once per launch.
@MainActor
enum SyncSetup {
    static let shared: (merging: any SyncMerging, service: any PeerSyncTransporting)? = {
        // Unit tests run inside the app, and must not open the radio or the Keychain.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, case let .success(container) = AppStore.shared else { return nil }
        if AppConfiguration.usesSampleData { return sample(container) }
        let engine = SyncMergeEngine(modelContainer: container)
        return (engine, LocalPeerSyncService(merger: engine))
    }()

    /// Sample data can try out syncing, but as another device: it never touches real pairings, settings or backups.
    private static func sample(_ container: ModelContainer) -> (merging: any SyncMerging, service: any PeerSyncTransporting) {
        let suite = "PitakaSampleSync", settings = UserDefaults(suiteName: suite) ?? .standard
        settings.removePersistentDomain(forName: suite)
        let me = PeerCard(id: UUID().uuidString, name: DeviceIdentity.name)
        let folder = URL.temporaryDirectory.appending(path: "SampleSyncBackups-\(me.id)")
        let engine = SyncMergeEngine(modelContainer: container, backupFolder: folder, settingsSuite: suite, deviceID: me.id)
        if AppConfiguration.isScreenshotDemo { return (engine, ScreenshotDemoSync()) }
        return (engine, LocalPeerSyncService(merger: engine, me: me, keys: TemporaryPeerKeys(), defaults: settings))
    }
}

/// Forgotten when the app quits.
private final class TemporaryPeerKeys: PeerKeyStoring {
    private let secrets = Mutex<[String: SymmetricKey]>([:])

    func save(_ secret: SymmetricKey, for peerID: String) { secrets.withLock { $0[peerID] = secret } }
    func secret(for peerID: String) -> SymmetricKey? { secrets.withLock { $0[peerID] } }
    func delete(_ peerID: String) { secrets.withLock { $0[peerID] = nil } }
    func deleteAll(except peerIDs: Set<String>) { secrets.withLock { $0 = $0.filter { peerIDs.contains($0.key) } } }
}
