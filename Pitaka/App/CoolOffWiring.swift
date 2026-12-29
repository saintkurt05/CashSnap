import Observation
import SwiftData
import SwiftUI

/// Answers a cool-off reminder. Holds a request to open one until the first screen is there to show it.
@MainActor
@Observable
final class CoolOffRequest {
    static let shared = CoolOffRequest()
    var itemID: UUID?

    func answer(_ action: CoolOffNotificationAction, for id: UUID) async {
        guard action != .reviewInApp else { return itemID = id }
        do {
            let context = try ExpenseLogger.sharedContext()
            // Decided on another device already, or deleted: there is nothing left to answer.
            guard let item = try context.fetch(FetchDescriptor<CoolOffItem>(predicate: #Predicate { $0.id == id })).first, item.status == .cooling else { return }
            let vault = CoolOffVaultService(context: context, scheduler: CoolOffNotificationScheduler.shared)
            if action == .skipAndKeep { try vault.skipAndKeep(item) } else { try vault.extendCooldown(item) }
            await vault.finishReminders()
        } catch {
            // Not saved, so ask again in the app.
            itemID = id
        }
    }
}

/// The vault, with the two things that go through the logging sheet: buying after all, and moving what was kept.
struct CoolOffVaultSheet: View {
    private struct Entry: Identifiable {
        let id = UUID()
        let model: QuickLogModel
    }
    @State private var entry: Entry?
    @State private var opening: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CoolOffVaultView(opening: $opening) { entry = Entry(model: QuickLogModel(buying: $0)) } onMoveToSavings: { entry = Entry(model: QuickLogModel(saving: $0)) }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .sheetSize(width: 520, height: 640)
        .sheet(item: $entry, onDismiss: takeRequest) { QuickLogSheet($0.model) }
        // Another reminder may be tapped while this is open.
        .onChange(of: CoolOffRequest.shared.itemID, initial: true) { takeRequest() }
    }

    /// Waits for the logging sheet, so nothing half typed is lost.
    private func takeRequest() {
        guard entry == nil, let id = CoolOffRequest.shared.itemID else { return }
        opening = id
        CoolOffRequest.shared.itemID = nil
    }
}

/// Opens the vault when a reminder is tapped, and keeps pending reminders right after a sync, a restore or a change of privacy.
struct CoolOffReminders: ViewModifier {
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    @Query private var items: [CoolOffItem]
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false
    @AppStorage(AppLock.storageKey) private var isLocked = false

    private struct Wanted: Equatable {
        let reminders: [CoolOffReminder]
        let isHidden: Bool
        /// Coming back also picks up a permission given in the system's settings.
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        let wanted = Wanted(reminders: items.filter { $0.status == .cooling }.map(CoolOffReminder.init).sorted { $0.notificationIdentifier < $1.notificationIdentifier },
                            isHidden: isPrivate || isLocked, isActive: scenePhase == .active)
        content
            .onChange(of: CoolOffRequest.shared.itemID, initial: true) { _, id in if id != nil { navigation.isShowingVault = true } }
            .task(id: wanted) {
                // Sample data shares this app's reminders with the real ledger, and must not replace them.
                guard !AppConfiguration.usesSampleData else { return }
                await CoolOffNotificationScheduler.shared.refresh(wanted.reminders)
            }
    }
}

/// "2 cooling off • 1 ready", or what was kept this month.
struct CoolOffPill: View {
    let stats: CoolOffStats
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: "hourglass").foregroundStyle(AppTheme.muted).accessibilityHidden(true)
                if stats.activeCoolingCount > 0 {
                    Text(waiting)
                } else {
                    Text(Format.money(stats.totalSavedThisMonthPHP)).monospacedDigit().contentTransition(.numericText()).privacyMasked()
                    Text("kept this month")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.subheadline).foregroundStyle(AppTheme.muted).frame(minHeight: Platform.rowHeight).contentShape(.rect)
        }
        .rowButtonStyle()
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the cool-off vault")
    }

    private var waiting: String {
        [stats.stillWaitingCount > 0 ? "\(stats.stillWaitingCount) cooling off" : nil, stats.readyToReviewCount > 0 ? "\(stats.readyToReviewCount) ready" : nil]
            .compactMap { $0 }.joined(separator: " • ")
    }
}
