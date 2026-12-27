import SwiftData
import SwiftUI

/// One unpaid due date. From its due day on, it can be logged in one tap.
struct DueBillRow: View {
    let bill: DueBill
    var offersLogging = false

    private var due: String {
        let day = Calendar.current.isDateInToday(bill.dueDate) ? "Today" : Calendar.current.isDateInTomorrow(bill.dueDate) ? "Tomorrow"
            : bill.dueDate.formatted(.dateTime.month(.abbreviated).day())
        return bill.isOverdue ? "Overdue since \(day)" : day
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            SubscriptionLogoBadge(badge: bill.badge)
            VStack(alignment: .leading, spacing: Space.s) {
                AdaptiveRow {
                    Text(bill.name)
                    Text([due, bill.accountName].compactMap { $0 }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(bill.isOverdue ? AppTheme.caution : AppTheme.muted)
                } trailing: {
                    Text(bill.amountInBase.map(Format.money) ?? Format.amount(bill.amount, code: bill.currencyCode)).privacyMasked()
                    if bill.amountInBase != nil, bill.currencyCode != AppDefaults.baseCurrencyCode {
                        Text(Format.amount(bill.amount, code: bill.currencyCode)).font(.subheadline).foregroundStyle(AppTheme.muted).privacyMasked(width: 44)
                    }
                }
                .monospacedDigit()
                .accessibilityElement(children: .combine)
                if offersLogging, bill.isDue { LogNowButtons(due: bill) }
            }
            .rowSeparatorStartsHere()
        }
    }
}

private struct LogNowButtons: View {
    let due: DueBill
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @State private var errorMessage: String?
    @State private var confirmsSkip = false

    var body: some View {
        // Side by side, or stacked when large text leaves no room.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) { buttons }
            VStack(alignment: .leading, spacing: Space.s) { buttons }
        }
        .buttonBorderShape(.capsule).font(.subheadline.weight(.semibold)).lineLimit(1)
        .confirmationDialog("Skip \(due.name) this time?", isPresented: $confirmsSkip, titleVisibility: .visible) {
            Button("Skip this payment") { perform { try $0.skipNext($1, through: due.dueDate) } }
        } message: { Text("Nothing is logged, and it won’t be asked for again.") }
        .alert("Couldn’t log this bill", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {} message: { Text(errorMessage ?? "") }
    }

    /// With the style's own padding, a 30 point label makes a 44 point button.
    @ViewBuilder private var buttons: some View {
        Button { perform { try $0.log($1, for: due.occurrence, rate: market.liveRate) } } label: { Text("Log now").frame(minHeight: 30) }
            .buttonStyle(.borderedProminent).tint(AppTheme.action)
            .accessibilityLabel("Log \(due.name) now")
        // Skipping a later date would silently skip the earlier ones too.
        if due.isOldest {
            Button { confirmsSkip = true } label: { Text("Skip").frame(minHeight: 30) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Skip \(due.name)")
        }
    }

    private func perform(_ work: (LedgerService, RecurringBill) throws -> Void) {
        let id = due.billID
        do {
            guard let bill = try context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.id == id })).first else { return }
            try withAnimation { try work(LedgerService(context: context), bill) }
            // The row is about to leave, taking any trigger with it, so play this one directly.
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
