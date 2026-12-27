import SwiftData
import SwiftUI

struct RootView: View {
    private enum Screen { case overview, accounts, bills, activity }

    @Environment(MarketStore.self) private var market
    @Environment(AppLock.self) private var lock
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @State private var screen = Screen.overview
    @State private var isLogging = false

    var body: some View {
        TabView(selection: $screen) {
            Tab("Overview", systemImage: "house", value: Screen.overview) { OverviewView { screen = .accounts }.quickLogButton { isLogging = true } }
            Tab("Accounts", systemImage: "creditcard", value: Screen.accounts) { AccountsView().quickLogButton { isLogging = true } }
            Tab("Bills", systemImage: "calendar", value: Screen.bills) { BillsView().quickLogButton { isLogging = true } }
            Tab("Activity", systemImage: "list.bullet", value: Screen.activity) { ActivityView().quickLogButton { isLogging = true } }
        }
        .sheet(isPresented: $isLogging) { QuickLogSheet() }
        .environment(\.isPrivacyModeEnabled, isPrivate)
        .lockCover(lock, appearance: appearance)
        .windowAppearance(appearance)
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await lock.didBecomeActive() }
            case .inactive: lock.willResignActive()
            case .background: lock.didEnterBackground()
            @unknown default: break
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // Base-currency bills need no rate, so they don't wait for the network.
            let bills = RecurringBillProcessor(context: context)
            bills.run(rate: nil)
            await market.refreshIfStale(in: context)
            bills.run(rate: market.liveRate)
        }
    }
}

#Preview("Sample") { PreviewContainer { RootView() } }
#Preview("First launch, offline") { PreviewContainer(sampleActivity: false, failure: .offline) { RootView() } }
