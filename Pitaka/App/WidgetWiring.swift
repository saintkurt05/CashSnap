#if os(iOS)
import SwiftData
import SwiftUI
import WidgetKit

/// Keeps the Home Screen widget in step with the ledger, also when Siri or a bank message logs something with no screen open.
@MainActor
enum WidgetUpdater {
    private static var observer: (any NSObjectProtocol)?

    static func start() {
        // Sample data must not replace the real figure.
        guard observer == nil, !AppConfiguration.usesSampleData, case let .success(container) = AppStore.shared else { return }
        observer = observe(container.mainContext) { update() }
        update()
    }

    /// Runs `action` after every save, whoever made it.
    static func observe(_ context: ModelContext, _ action: @escaping @MainActor () -> Void) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: .main) { _ in MainActor.assumeIsolated { action() } }
    }

    static func update() {
        guard !AppConfiguration.usesSampleData, case let .success(container) = AppStore.shared,
              let glance = try? glance(from: container.mainContext, defaults: AppConfiguration.defaults) else { return }
        if SafeToSpendGlanceStore.save(glance, to: SafeToSpendGlanceStore.shared) { WidgetCenter.shared.reloadTimelines(ofKind: SafeToSpendGlanceStore.widgetKind) }
    }

    /// The same sum as Overview.
    static func glance(from context: ModelContext, defaults: UserDefaults, now: Date = .now, calendar: Calendar = .current) throws -> SafeToSpendGlance {
        if defaults.bool(forKey: PrivacyMode.storageKey) || defaults.bool(forKey: AppLock.storageKey) { return .hidden }
        guard try context.fetchCount(FetchDescriptor<Transaction>()) > 0 else { return .empty }
        let code = AppDefaults.baseCurrencyCode
        var rates = FetchDescriptor<FXRateSnapshot>(predicate: #Predicate { $0.baseCurrencyCode == code }, sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)])
        rates.fetchLimit = 1
        let payday = defaults.string(forKey: PaydaySchedule.storageKey).flatMap(PaydaySchedule.init) ?? AppDefaults.payday
        let buffer: Decimal = DecimalStorage.decode(defaults.string(forKey: SafeToSpendCalculator.bufferKey) ?? "")
        let safe = SafeToSpendCalculator(payday: payday, buffer: buffer, setAside: try context.fetch(FetchDescriptor<SavingsGoal>()).setAsideTotal, calendar: calendar)
            .snapshot(accounts: try context.fetch(FetchDescriptor<Account>()), bills: try context.fetch(FetchDescriptor<RecurringBill>()),
                      people: try context.fetch(FetchDescriptor<DebtPerson>()), rate: try context.fetch(rates).first?.rate, now: now)
        guard safe.uncounted.isEmpty else { return .incomplete }
        let note = switch safe.shortage {
        case .bills: "needed for \(["bills", safe.debts.isEmpty ? nil : "debts", safe.setAside > 0 ? "goals" : nil].compactMap { $0 }.formatted(.list(type: .and)))"
        case .buffer: safe.setAside > 0 ? "short of your buffer and goals" : "short of your buffer"
        case .goals: "too much set aside for goals"
        case .balance: "needed to cover your accounts"
        case nil: ""
        }
        return .known(.init(pool: DecimalStorage.encode(safe.safePool), end: safe.nextPayday, currencyCode: code, shortNote: note))
    }
}

/// Settings that change the figure or hide it. Hiding reaches the widget at once.
struct WidgetSettings: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false
    @AppStorage(AppLock.storageKey) private var isLocked = false
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var buffer = ""

    private struct Inputs: Equatable {
        let isHidden: Bool, payday: PaydaySchedule, buffer: String, phase: ScenePhase
    }

    func body(content: Content) -> some View {
        content.onChange(of: Inputs(isHidden: isPrivate || isLocked, payday: payday, buffer: buffer, phase: scenePhase), initial: true) { WidgetUpdater.update() }
    }
}
#endif
