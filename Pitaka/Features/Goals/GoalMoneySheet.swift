import SwiftData
import SwiftUI

/// Sets money aside for a goal, or takes some back. Says so first when it is more than is safe to spend.
struct GoalMoneySheet: View {
    private enum Direction: String, CaseIterable, Identifiable {
        case setAside = "Set aside", takeBack = "Take back"
        var id: String { rawValue }
    }

    private let goal: SavingsGoal
    private let title: String
    @State private var direction = Direction.setAside
    @State private var text = ""
    @State private var failure: String?
    @FocusState private var isTyping: Bool
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var buffer = ""
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query private var people: [DebtPerson]
    @Query private var goals: [SavingsGoal]

    init(goal: SavingsGoal) {
        self.goal = goal
        title = goal.name
    }

    private var amount: Decimal? { Format.parse(text).flatMap { $0 > 0 ? $0 : nil } }
    /// A sync can remove the goal while this is open.
    private var held: Decimal { goal.isInLedger ? goal.setAside : 0 }
    private var isTooMuch: Bool { direction == .takeBack && (amount ?? 0) > held }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    Section {
                        if held > 0 {
                            // Segments don't grow with the text size, so the largest sizes get a menu.
                            if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
                        }
                        NumberField(label: "Amount", unit: AppDefaults.baseCurrencyCode, text: $text, isTyping: $isTyping)
                    } footer: { footer }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(direction.rawValue, action: save).disabled(amount == nil || isTooMuch) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize(height: 320)
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.selection, trigger: direction)
        .onAppear { isTyping = true }
    }

    private var picker: some View { Picker("What to do", selection: $direction) { ForEach(Direction.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden() }

    @ViewBuilder private var footer: some View {
        switch direction {
        case .takeBack:
            if isTooMuch { Text(SavingsGoalError.moreThanSetAside.localizedDescription).foregroundStyle(AppTheme.caution) }
            else if isHidden { Text("Counts in Safe to spend again.").foregroundStyle(AppTheme.muted) }
            else { Text("\(Format.moneyShort(held)) is set aside. What you take back counts in Safe to spend again.").foregroundStyle(AppTheme.muted) }
        case .setAside:
            // Even a warning would give away how much there is.
            if isHidden { Text("Show balances to see what is safe to spend.").foregroundStyle(AppTheme.muted) }
            else {
                let safe = safePool
                if safe <= 0 { Text("Nothing is safe to spend right now. You can still set this aside, but you’d be short.").foregroundStyle(AppTheme.caution) }
                else if let amount, amount > safe {
                    Text("That’s \(Format.moneyShort(amount - safe)) more than is safe to spend. You can still set it aside, but you’d be short.").foregroundStyle(AppTheme.caution)
                } else { Text("\(Format.moneyShort(safe)) is safe to spend. The money stays in its account.").foregroundStyle(AppTheme.muted) }
            }
        }
    }

    private var safePool: Decimal {
        SafeToSpendCalculator(payday: payday, buffer: DecimalStorage.decode(buffer), setAside: goals.setAsideTotal)
            .snapshot(accounts: accounts, bills: bills, people: people, rate: market.usdRate).safePool
    }

    private func save() {
        guard let amount else { return }
        let service = SavingsGoalService(context: context)
        do {
            if direction == .setAside { try service.setAside(amount, for: goal) } else { try service.takeBack(amount, from: goal) }
            Platform.playSuccess()
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 500)) { ModesPreview { GoalMoneyPreview() } }
#Preview("Largest text") { GoalMoneyPreview().dynamicTypeSize(.accessibility5) }

private struct GoalMoneyPreview: View {
    var body: some View { PreviewContainer { First() } }

    private struct First: View {
        @Query private var goals: [SavingsGoal]
        var body: some View { if let goal = goals.first { GoalMoneySheet(goal: goal) } }
    }
}
