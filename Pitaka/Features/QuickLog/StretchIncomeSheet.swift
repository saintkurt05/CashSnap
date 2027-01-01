import SwiftData
import SwiftUI

/// Asked after logging a stipend, when no payday is fixed: how long the money must last.
struct StretchIncomeSheet: View {
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var buffer = ""
    @State private var end: Date?
    @Environment(MarketStore.self) private var market
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query private var people: [DebtPerson]
    @Query private var goals: [SavingsGoal]

    var body: some View {
        let current = snapshot(payday), chosen = end ?? current.lastDay
        NavigationStack {
            GroupedList {
                Group {
                    Section {
                        ForEach(PaydaySchedule.stretches(), id: \.end) { stretch in
                            StretchRow(title: stretch.title, detail: stretch.isMonthEnd ? nil : Self.day(stretch.end), pace: snapshot(.flexible(through: stretch.end)).dailyPace,
                                       isSelected: Calendar.current.isDate(stretch.end, inSameDayAs: chosen)) { end = stretch.end }
                        }
                        DatePicker("Another date", selection: Binding(get: { chosen }, set: { end = $0 }), in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    } header: {
                        Text("How long should your money last?").font(.headline).foregroundStyle(AppTheme.ink).textCase(nil)
                    } footer: {
                        Text("All the money you can spend, after bills and debts due by then\(goals.setAsideTotal > 0 ? ", and after what you set aside for goals" : ""). It was set to last until \(Self.day(current.lastDay)).").foregroundStyle(AppTheme.muted)
                    }
                    Section {
                        ValueRow("Safe to spend until \(Self.day(chosen))") {
                            let safe = snapshot(.flexible(through: chosen))
                            Text("\(Format.moneyWhole(safe.dailyPace)) / day").accessibilityLabel("\(Format.moneyWhole(safe.dailyPace)) a day").privacyMasked()
                        }
                        .fontWeight(.semibold)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Saved")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { if let end { payday = .flexible(through: end) }; dismiss() } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.selection, trigger: end)
    }

    private func snapshot(_ schedule: PaydaySchedule) -> SafeToSpendSnapshot {
        SafeToSpendCalculator(payday: schedule, buffer: DecimalStorage.decode(buffer), setAside: goals.setAsideTotal).snapshot(accounts: accounts, bills: bills, people: people, rate: market.usdRate)
    }
    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
}

/// A day to stretch the money to, with what that leaves each day.
struct StretchRow: View {
    let title: String
    var detail: String?
    let pace: Decimal
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                ValueRow(detail.map { "\(title), \($0)" } ?? title) {
                    Text("\(Format.moneyWhole(pace)) / day").accessibilityLabel("\(Format.moneyWhole(pace)) a day").privacyMasked()
                }
                .foregroundStyle(AppTheme.ink)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(AppTheme.muted))
                    .contentTransition(.symbolEffect(.replace))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview { PreviewContainer { StretchIncomeSheet() } }
