import SwiftUI

/// "₱680 / day safe to spend • 9 days left". Amber when bills need more than there is, never red.
struct SafeToSpendPaceLine: View {
    let snapshot: SafeToSpendSnapshot
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let words = Self.words(for: snapshot, isHidden: isHidden)
        // One text, so it wraps as a sentence at large sizes.
        (Text(words.pace).fontWeight(.semibold).foregroundStyle(isShort ? AppTheme.caution : AppTheme.ink)
            + Text(words.rest).foregroundStyle(isShort ? AppTheme.caution : AppTheme.muted))
            .font(.subheadline).monospacedDigit()
            .contentTransition(reducesMotion ? .opacity : .numericText())
            .animation(.smooth(duration: 0.4), value: words.pace + words.rest)
            .accessibilityLabel(isHidden ? "Daily amount hidden, \(Self.daysLeft(snapshot))" : (words.pace + words.rest).replacing(" / day", with: " a day").replacing(" • ", with: ", "))
    }

    /// The color would give away what privacy mode hides.
    private var isShort: Bool { snapshot.shortage != nil && !isHidden }

    static func words(for snapshot: SafeToSpendSnapshot, isHidden: Bool) -> (pace: String, rest: String) {
        if isHidden { return ("•••• / day", " safe to spend • \(daysLeft(snapshot))") }
        let pace = "\(Format.moneyWhole(snapshot.dailyPace)) / day"
        // Rounded up, so covering it is always enough.
        let needed = Format.moneyWhole(snapshot.shortfall.rounded(.up))
        let bills = ["bills", snapshot.debts.isEmpty ? nil : "debts", snapshot.setAside > 0 ? "goals" : nil].compactMap { $0 }.formatted(.list(type: .and))
        return switch snapshot.shortage {
        case .bills: (pace, " • \(needed) needed for upcoming \(bills)")
        case .buffer: (pace, " • \(needed) short of your buffer\(snapshot.setAside > 0 ? " and goals" : "")")
        case .goals: (pace, " • \(needed) too much set aside for goals")
        case .balance: (pace, " • \(needed) needed to cover your accounts and \(bills)")
        case nil: (pace, " safe to spend • \(daysLeft(snapshot))")
        }
    }

    static func daysLeft(_ snapshot: SafeToSpendSnapshot) -> String {
        snapshot.daysUntilPayday == 1 ? "1 day left" : "\(snapshot.daysUntilPayday) days left"
    }
}

/// Invented figures for previews: 9 days, two bills, one of them short of money.
@MainActor
enum SafeToSpendPreview {
    static let healthy = make(18_500)
    static let short = make(11_180)

    private static func make(_ balance: Decimal) -> SafeToSpendSnapshot {
        let badge = BillBadge(name: "Rent", category: .rent)
        let bill = DueBill(id: "rent", billID: UUID(), occurrence: .init(dueDate: .now, periodKey: ""), name: "Rent", badge: badge, accountName: nil, isDue: false,
                           isOverdue: false, isOldest: true, amount: 12_380, currencyCode: AppDefaults.baseCurrencyCode, amountInBase: 12_380)
        return SafeToSpendSnapshot(holdings: [.init(id: UUID(), name: "Cash", balance: balance)], parked: [], unpaid: [bill], paid: [], buffer: 0,
                                   nextPayday: .now.addingTimeInterval(9 * 86_400), daysUntilPayday: 9)
    }
}

#Preview("Light, dark, privacy; then short", traits: .fixedLayout(width: 1180, height: 260)) {
    ModesPreview {
        List {
            SafeToSpendPaceLine(snapshot: SafeToSpendPreview.healthy).themedRows()
            SafeToSpendPaceLine(snapshot: SafeToSpendPreview.short).themedRows()
        }
        .themedScreen()
    }
}
#Preview("Largest text") { SafeToSpendPaceLine(snapshot: SafeToSpendPreview.healthy).padding().dynamicTypeSize(.accessibility5) }
