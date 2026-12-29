import Observation
import SwiftData
import SwiftUI

/// Holds a tapped due reminder until the first screen is there to answer it.
@MainActor
@Observable
final class DueReminderRequest {
    static let shared = DueReminderRequest()
    var screen: AppNavigation.Screen?
}

/// Opens the right screen when a due reminder is tapped, and keeps pending ones right as bills and debts change.
struct DueReminders: ViewModifier {
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    @Query private var bills: [RecurringBill]
    @Query private var people: [DebtPerson]
    // Works the list out again when something is paid.
    @Query private var transactions: [Transaction]
    @Query private var payments: [DebtPayment]
    @Query private var debts: [DebtEntry]
    @AppStorage(DueReminder.storageKey) private var isOn = false
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false
    @AppStorage(AppLock.storageKey) private var isLocked = false

    private struct Wanted: Equatable {
        let reminders: [DueReminder]
        let isHidden: Bool
        /// Coming back also picks up a new day, and a permission given in the system's settings.
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        let _ = (transactions.count, payments.count, debts.count)
        let wanted = Wanted(reminders: isOn ? DueReminder.upcoming(bills: bills, people: people) : [], isHidden: isPrivate || isLocked, isActive: scenePhase == .active)
        content
            .onChange(of: DueReminderRequest.shared.screen, initial: true) { _, screen in
                guard let screen else { return }
                DueReminderRequest.shared.screen = nil
                // On the Mac, switching would close a sheet along with what was typed in it.
                if !Platform.hasOpenSheet { navigation.screen = screen }
            }
            .task(id: wanted) {
                // Sample data shares this app's reminders with the real ledger, and must not replace them.
                guard !AppConfiguration.usesSampleData else { return }
                await DueReminderScheduler.shared.refresh(wanted.reminders, isHidden: wanted.isHidden, isSeen: wanted.isActive)
            }
    }
}

/// The switch in Settings. It stays off until notifications are allowed.
struct DueReminderSection: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(DueReminder.storageKey) private var isOn = false
    @State private var isBlocked = false

    var body: some View {
        Section {
            Toggle("Bills and debts", isOn: Binding(get: { isOn }, set: { on in Task { await set(on) } }))
            if isBlocked, let url = Platform.notificationSettingsURL {
                Button("Allow notifications in Settings") { openURL(url) }
            }
        } header: { Text("Reminders").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if isBlocked { Label("Notifications are off for CashSnap.", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                Text("At 9 AM, \(DueReminder.leadDays) days before and on the day. Never shows amounts, and leaves out names while balances are hidden or the app lock is on. Only for this \(Platform.deviceKind).")
            }
            .foregroundStyle(AppTheme.muted)
        }
        .task(id: scenePhase) {
            if isOn { isBlocked = !(await DueReminderScheduler.shared.isAllowed()) }
            else if await DueReminderScheduler.shared.isAllowed() { isBlocked = false }
        }
    }

    private func set(_ on: Bool) async {
        guard on else { isOn = false; isBlocked = false; return }
        let isAllowed = await DueReminderScheduler.shared.requestPermission()
        isBlocked = !isAllowed
        isOn = isAllowed
    }
}
