import SwiftData
import SwiftUI

@main
struct PitakaApp: App {
    @State private var market = MarketStore(service: AppConfiguration.makePriceService())
    @State private var lock = AppLock()

    init() {
        // Lets Siri offer the categories by name.
        PitakaShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            switch AppStore.shared {
            case let .success(container):
                RootView().environment(market).environment(lock).modelContainer(container)
            case let .failure(error):
                ContentUnavailableView("Your ledger couldn’t be opened", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("Nothing was deleted. Restart the app, and free up storage if it’s low.\n\n\(error.localizedDescription)"))
            }
        }
    }
}
