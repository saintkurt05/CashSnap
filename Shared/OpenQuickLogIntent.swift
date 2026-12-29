import AppIntents
import Observation

/// Opens CashSnap on the logging sheet. Compiled into the app and its controls: the control shows it, the app runs it.
struct OpenQuickLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Open quick log"
    static let description = IntentDescription("Opens CashSnap with the number pad ready.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickLogRequest.shared.isWaiting = true
        return .result()
    }
}

/// Holds the request until the app's first screen is there to answer it.
@MainActor
@Observable
final class QuickLogRequest {
    static let shared = QuickLogRequest()
    var isWaiting = false
}
