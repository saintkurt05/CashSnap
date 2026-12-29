import SwiftData
import SwiftUI

/// The Bills tab: what is due now, what a month costs, and every bill.
struct BillsView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    // Redraws the list when a payment is logged or deleted.
    @Query private var transactions: [Transaction]
    @State private var editing: EditorRequest?

    private struct EditorRequest: Identifiable {
        let id = UUID()
        var bill: RecurringBill?
    }

    var body: some View {
        let _ = (scenePhase, transactions.count)
        let active = bills.filter(\.isActive)
        let due = DueBill.unpaid(bills, through: .now, rate: market.usdRate)
        NavigationStack {
            GroupedList {
                Group {
                    if bills.isEmpty {
                        empty
                    } else {
                        if !due.isEmpty { Section(muted: "Due") { ForEach(due) { DueBillRow(bill: $0, offersLogging: true) } } }
                        totals
                        list("Subscriptions", active.filter { !$0.category.isEssential })
                        list("Essentials", active.filter(\.category.isEssential))
                        list("Paused", bills.filter { !$0.isActive })
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Bills")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Add bill") { editing = EditorRequest() } }
                ToolbarItem(placement: .topBarTrailing) { PrivacyButton() }
            }
            .refreshable { await market.refresh(in: context) }
            .sheet(item: $editing) { BillEditorSheet(bill: $0.bill) }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No bills yet", systemImage: "calendar")
        } description: {
            Text("Add rent, load, internet or a subscription. CashSnap reminds you here when it’s due.")
        } actions: {
            Button("Add a bill") { editing = EditorRequest() }.buttonStyle(.borderedProminent).tint(AppTheme.action).buttonBorderShape(.capsule)
        }
    }

    private var totals: some View {
        let totals = BillTotals(bills, rate: market.usdRate)
        return Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Fixed costs per month").font(.subheadline).foregroundStyle(AppTheme.muted)
                Text(Format.money(totals.total)).font(.system(.largeTitle, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText()).privacyMasked(width: 180)
            }
            .padding(.vertical, Space.s)
            .accessibilityElement(children: .combine)
            ValueRow("Subscriptions") { Text(Format.money(totals.subscriptions)).privacyMasked() }
            ValueRow("Essentials") { Text(Format.money(totals.essentials)).privacyMasked() }
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if !totals.uncounted.isEmpty {
                    Text("\(totals.uncounted.formatted(.list(type: .and))) not counted: no exchange rate yet.").foregroundStyle(AppTheme.caution)
                }
                if bills.contains(where: { $0.isActive && $0.billingCycle != .monthly }) { Text("Weekly and yearly bills are averaged over 12 months.") }
                if bills.contains(where: { $0.isActive && !$0.isInBaseCurrency }) { MarketStatus() }
            }
            .foregroundStyle(AppTheme.muted)
        }
    }

    @ViewBuilder private func list(_ title: String, _ bills: [RecurringBill]) -> some View {
        if !bills.isEmpty {
            Section(muted: title) {
                ForEach(bills) { bill in
                    Button { editing = EditorRequest(bill: bill) } label: { BillRow(bill: bill, rate: market.usdRate).contentShape(.rect) }
                        .rowButtonStyle()
                        .foregroundStyle(.primary)
                        .accessibilityHint("Edits this bill")
                }
            }
        }
    }
}

private struct BillRow: View {
    let bill: RecurringBill
    let rate: Decimal?

    private var cycle: String {
        switch bill.billingCycle {
        case .weekly: "a week"
        case .monthly: "a month"
        case .yearly: "a year"
        }
    }
    private var detail: String {
        let aYearOn = Calendar.current.date(byAdding: .month, value: 13, to: .now) ?? .now
        let next = bill.isActive ? bill.unpaidOccurrences(through: aYearOn).first { $0.dueDate > .now }?.dueDate : nil
        // The year only helps when the date could be mistaken for a nearer one.
        let isFar = next.map { $0.timeIntervalSinceNow > 330 * 86_400 } ?? false
        let day = next.map { "Next \($0.formatted(isFar ? .dateTime.month(.abbreviated).day().year() : .dateTime.month(.abbreviated).day()))" }
        return [day, bill.payableAccount?.name ?? "No account set"].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            SubscriptionLogoBadge(badge: bill.badge)
            AdaptiveRow {
                Text(bill.name)
                Text(detail).font(.subheadline).foregroundStyle(AppTheme.muted)
                if bill.autoLogExpense, bill.isActive { Text("Logs itself").font(.subheadline).foregroundStyle(AppTheme.muted) }
            } trailing: {
                Text(bill.amountInBase(usdRate: rate).map(Format.money) ?? Format.amount(bill.amount, code: bill.currencyCode)).privacyMasked()
                Text(bill.isInBaseCurrency || rate == nil ? cycle : "\(Format.amount(bill.amount, code: bill.currencyCode)) \(cycle)")
                    .font(.subheadline).foregroundStyle(AppTheme.muted).privacyMasked(width: 44)
            }
            .monospacedDigit()
            .rowSeparatorStartsHere()
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Light and dark", traits: .fixedLayout(width: 780, height: 900)) {
    PreviewContainer {
        HStack(spacing: 0) { ForEach([ColorScheme.light, .dark], id: \.self) { BillsView().environment(\.colorScheme, $0) } }
    }
}
#Preview("Largest text") { PreviewContainer { BillsView() }.dynamicTypeSize(.accessibility5) }
#Preview("Offline") { PreviewContainer(sampleActivity: false, failure: .offline) { BillsView() } }
