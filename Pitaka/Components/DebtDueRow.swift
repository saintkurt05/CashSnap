import SwiftUI

/// One debt to pay back, laid out like `DueBillRow`.
struct DebtDueRow: View {
    let debt: SafeToSpendSnapshot.Debt

    private var initials: String { debt.personName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() }
    private var due: String? {
        guard let date = debt.dueDate else { return nil }
        let day = Calendar.current.isDateInToday(date) ? "Today" : Calendar.current.isDateInTomorrow(date) ? "Tomorrow"
            : date.formatted(.dateTime.month(.abbreviated).day())
        return debt.isOverdue ? "Overdue since \(day)" : day
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Text(initials).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.muted)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 40, height: 40).background(AppTheme.fill, in: .circle)
                .dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
            AdaptiveRow {
                Text(debt.personName)
                Text([due, debt.title].compactMap { $0 }.joined(separator: ", "))
                    .font(.subheadline).foregroundStyle(debt.isOverdue ? AppTheme.caution : AppTheme.muted)
            } trailing: { Text(Format.money(debt.amount)).privacyMasked() }
                .monospacedDigit()
                .rowSeparatorStartsHere()
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 260)) {
    ModesPreview {
        List {
            Group {
                DebtDueRow(debt: .init(id: UUID(), personName: "Ate Mia", title: "Groceries", amount: 850, dueDate: .now.addingTimeInterval(9 * 86_400), isOverdue: false))
                DebtDueRow(debt: .init(id: UUID(), personName: "Paolo", title: "Borrowed", amount: 300, dueDate: .now.addingTimeInterval(-3 * 86_400), isOverdue: true))
            }
            .themedRows()
        }
        .themedScreen()
    }
}
