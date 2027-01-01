import SwiftData
import SwiftUI

@main
struct PitakaApp: App {
    @State private var market = MarketStore(service: AppConfiguration.makePriceService())
    @State private var lock = AppLock(defaults: AppConfiguration.defaults)
    @State private var navigation = AppNavigation()

    init() {
        // Lets Siri offer the categories by name.
        PitakaShortcuts.updateAppShortcutParameters()
        AutoLogNotificationManager.shared.start()
        #if os(iOS)
        WidgetUpdater.start()
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        Window("CashSnap", id: "main") { withLedger { RootNavigationView() } }
            .defaultSize(width: 1180, height: 780).windowResizability(.contentMinSize)
            .commands { PitakaCommands(navigation: navigation, lock: lock, sync: SyncSetup.shared?.service) }
        Settings { withLedger { MacSettings() } }
        #else
        WindowGroup { withLedger { RootNavigationView() }.launchSplash() }
        #endif
    }

    @ViewBuilder private func withLedger(@ViewBuilder _ content: () -> some View) -> some View {
        switch AppStore.shared {
        case let .success(container):
            content().environment(market).environment(lock).environment(navigation)
                .environment(\.peerSync, SyncSetup.shared?.service).environment(\.syncMerging, SyncSetup.shared?.merging).modelContainer(container)
                .defaultAppStorage(AppConfiguration.defaults)
        case let .failure(error):
            ContentUnavailableView("Your ledger couldn’t be opened", systemImage: "externaldrive.badge.exclamationmark",
                                   description: Text("Nothing was deleted. Restart the app, and free up storage if it’s low.\n\n\(error.localizedDescription)"))
        }
    }
}

#if os(macOS)
/// The Settings window. It sits outside the main window, so it has to respect the lock on its own.
private struct MacSettings: View {
    @Environment(AppLock.self) private var lock
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false

    var body: some View {
        Group {
            if lock.isCovered { LockScreen(lock: lock) } else { NavigationStack { SettingsView() } }
        }
        .environment(\.isPrivacyModeEnabled, isPrivate)
        .frame(width: 520, height: 640)
    }
}
#endif
