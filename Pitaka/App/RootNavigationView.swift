import SwiftData
import SwiftUI

/// The four screens: tabs on iPhone, a sidebar on the Mac. Everything around them is shared.
struct RootNavigationView: View {
    @Environment(MarketStore.self) private var market
    @Environment(AppLock.self) private var lock
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.peerSync) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        @Bindable var navigation = navigation
        screens
            .sheet(isPresented: $navigation.isLogging) { QuickLogSheet() }
            .sheet(isPresented: $navigation.isSyncing) { DeviceSyncView(syncsNow: true) }
            .sheet(isPresented: $navigation.isShowingVault) { CoolOffVaultSheet() }
            .sheet(isPresented: $navigation.isShowingGoals) { SavingsGoalsSheet() }
            .modifier(CoolOffReminders())
            .modifier(DueReminders())
            .onAppear { ScreenshotDemo.open(navigation) }
            #if os(iOS)
            .modifier(WidgetSettings())
            .onChange(of: QuickLogRequest.shared.isWaiting, initial: true) { _, isWaiting in
                guard isWaiting else { return }
                QuickLogRequest.shared.isWaiting = false
                navigation.isLogging = true
            }
            #endif
            .environment(\.isPrivacyModeEnabled, isPrivate)
            .lockCover(lock, appearance: appearance)
            .windowAppearance(appearance)
            .followsScreen(lock)
            // Inactive is still open: another Mac window in front, or an iPhone permission question over CashSnap.
            .onChange(of: scenePhase, initial: true) { _, phase in sync?.setActive(phase != .background) }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                // Base-currency bills need no rate, so they don't wait for the network.
                let bills = RecurringBillProcessor(context: context)
                bills.run(rate: nil)
                await market.refreshIfStale(in: context)
                bills.run(rate: market.liveRate)
            }
    }

    #if os(iOS)
    private var screens: some View {
        @Bindable var navigation = navigation
        return TabView(selection: $navigation.screen) {
            ForEach(AppNavigation.Screen.allCases) { screen in
                Tab(screen.title, systemImage: screen.symbolName, value: screen) { page(screen).quickLogButton { navigation.isLogging = true } }
            }
        }
    }
    #else
    private var screens: some View {
        NavigationSplitView {
            List(AppNavigation.Screen.allCases, selection: Binding(get: { navigation.screen }, set: { if let new = $0 { navigation.screen = new } })) { screen in
                Label(screen.title, systemImage: screen.symbolName).tag(screen)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            .safeAreaInset(edge: .bottom) { SyncPill().padding(Space.m) }
        } detail: {
            page(navigation.screen).toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Log a transaction", systemImage: "plus") { navigation.isLogging = true }.help("Log a transaction (⌘N)")
                }
            }
        }
        // The title bar adds 52, for a window of 960 by 640.
        .frame(minWidth: 960, minHeight: 588)
    }
    #endif

    @ViewBuilder private func page(_ screen: AppNavigation.Screen) -> some View {
        switch screen {
        case .overview: OverviewView { navigation.screen = .accounts }
        case .accounts: AccountsView()
        case .bills: BillsView()
        case .activity: ActivityView()
        }
    }
}

extension View {
    /// Tells the lock when CashSnap leaves and returns to the screen.
    fileprivate func followsScreen(_ lock: AppLock) -> some View { modifier(ScreenFollower(lock: lock)) }
}

private struct ScreenFollower: ViewModifier {
    let lock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: Task { await lock.didBecomeActive() }
                // On the Mac this only means another window is in front, with CashSnap still in use beside it.
                case .inactive: if !Platform.isMac { lock.willResignActive() }
                case .background: lock.didEnterBackground()
                @unknown default: break
                }
            }
            #if os(macOS)
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in lock.didEnterBackground() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in lock.didEnterBackground() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in lock.didEnterBackground() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await lock.didBecomeActive() } }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in Task { await lock.didBecomeActive() } }
            #endif
    }
}

#if os(macOS)
/// Every shortcut is also a menu item, so it can be found.
struct PitakaCommands: Commands {
    let navigation: AppNavigation
    let lock: AppLock
    let sync: (any PeerSyncTransporting)?
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PrivacyMode.storageKey, store: AppConfiguration.defaults) private var isPrivate = false

    private var isBlocked: Bool { lock.isCovered || navigation.isLogging || navigation.isSyncing || navigation.isShowingVault || navigation.isShowingGoals }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Log a Transaction") { show { navigation.isLogging = true } }.keyboardShortcut("n").disabled(isBlocked)
            Button("Sync Now") {
                // The sync screen is the one sheet this command belongs to.
                if navigation.isSyncing { sync?.syncIfPaired() } else { show { navigation.isSyncing = true } }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(lock.isCovered || navigation.isLogging || navigation.isShowingVault || navigation.isShowingGoals)
            Button("Cool-Off Vault") { show { navigation.isShowingVault = true } }.disabled(isBlocked)
            Button("Savings Goals") { show { navigation.isShowingGoals = true } }.disabled(isBlocked)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(AppNavigation.Screen.allCases.enumerated()), id: \.element) { index, screen in
                Button(screen.title) { show { navigation.screen = screen } }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)"))).disabled(isBlocked)
            }
            Divider()
            Button(isPrivate ? "Show Balances" : "Hide Balances") {
                guard !lock.isCovered else { return NSSound.beep() }
                Task { await PrivacyMode.set(!isPrivate) }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(lock.isCovered)
            Divider()
        }
        SidebarCommands()
        // There is no help book, so the item would only say that help isn't available.
        CommandGroup(replacing: .help) {}
    }

    /// Settings may be in front, or the window minimized. Checked when pressed, because a menu can lag behind,
    /// and any screen may have a sheet open. A second one would stack on it, and switching the screen would lose
    /// what was being typed there.
    private func show(_ change: () -> Void) {
        let window = NSApplication.shared.windows.first { $0.identifier?.rawValue == "main" }
        guard !lock.isCovered, window?.attachedSheet == nil else { return NSSound.beep() }
        openWindow(id: "main")
        change()
    }
}
#endif

#Preview("Sample") { PreviewContainer { RootNavigationView() } }
#Preview("First launch, offline") { PreviewContainer(sampleActivity: false, failure: .offline) { RootNavigationView() } }
