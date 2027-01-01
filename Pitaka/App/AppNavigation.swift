import Observation

/// Which screen is open. Shared, so the Mac's menu commands can drive it.
@MainActor
@Observable
final class AppNavigation {
    enum Screen: String, CaseIterable, Identifiable {
        case overview, accounts, bills, activity

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbolName: String {
            switch self {
            case .overview: "house"
            case .accounts: "creditcard"
            case .bills: "calendar"
            case .activity: "list.bullet"
            }
        }
    }

    var screen = Screen.overview
    var isLogging = false
    var isSyncing = false
    var isShowingVault = false
    var isShowingGoals = false
}
