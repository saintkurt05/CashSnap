import SwiftData
import SwiftUI

/// A calm look back at one month, and a checklist to confirm every balance.
struct MonthReviewSheet: View {
    @State private var month: Date
    @State private var fixing: Account?
    @AppStorage(ReconcileChecks.storageKey) private var checks = ReconcileChecks()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var transactions: [Transaction]

    init(month: Date = .now) { _month = State(initialValue: month) }

    var body: some View {
        let review = MonthReview(transactions, month: month)
        NavigationStack {
            GroupedList {
                Group {
                    Section { stepper(review) }.listSectionSpacing(.compact)
                    if review.totals.isEmpty {
                        Section { Text("Nothing logged in \(monthName(review.month))").foregroundStyle(AppTheme.muted) }
                    } else {
                        totalsSection(review.totals)
                        if !review.topCategories.isEmpty { categoriesSection(review.topCategories) }
                    }
                    checklist
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Monthly review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $fixing) { ReconcileSheet(account: $0) }
            .sensoryFeedback(.selection, trigger: month)
            .sensoryFeedback(.selection, trigger: checks)
        }
        .sheetSize()
    }

    private func monthName(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).year()) }

    // MARK: Month

    private func stepper(_ review: MonthReview) -> some View {
        HStack(spacing: Space.s) {
            stepButton("Previous month", symbolName: "chevron.left", to: review.previousMonth)
            Text(monthName(review.month)).font(.headline).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            stepButton("Next month", symbolName: "chevron.right", to: review.nextMonth)
        }
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
    }

    private func stepButton(_ label: String, symbolName: String, to target: Date?) -> some View {
        Button { if let target { month = target } } label: {
            Image(systemName: symbolName).font(.body.weight(.semibold))
                .frame(width: CardMetrics.hitTarget, height: CardMetrics.hitTarget).contentShape(.rect)
        }
        .buttonStyle(.borderless).disabled(target == nil)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(label)
    }

    // MARK: Figures

    private func totalsSection(_ totals: LedgerTotals) -> some View {
        Section {
            ValueRow("Spent") { Text(Format.money(totals.spent)).privacyMasked() }.fontWeight(.semibold)
            ValueRow("Fees, included in spent") { Text(Format.money(totals.fees)).privacyMasked() }
            ValueRow("Came in") { Text(Format.money(totals.income)).privacyMasked() }
            ValueRow("Kept") { SignedAmount(text: Format.moneySigned(totals.net), value: totals.net).privacyMasked() }
            ValueRow("Savings rate") {
                if let rate = totals.savingsRate { Text(Format.percent(rate)) } else { Text("No income logged").foregroundStyle(AppTheme.muted) }
            }
        } footer: {
            if totals.net < 0 { Text("More went out than came in.").foregroundStyle(AppTheme.muted) }
        }
    }

    private func categoriesSection(_ shares: [MonthReview.Share]) -> some View {
        Section(muted: "Where most of it went") {
            ForEach(shares) { share in
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    Image(systemName: share.symbolName).font(.body).foregroundStyle(AppTheme.muted).frame(width: Space.xl)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
                    AdaptiveRow {
                        Text(share.name)
                        Text("\(Format.percent(share.percent)) of spent").font(.subheadline).foregroundStyle(AppTheme.muted)
                    } trailing: {
                        Text(Format.money(share.amount)).privacyMasked()
                    }
                    .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Checklist

    private var checklist: some View {
        Section {
            ForEach(accounts.postable) { account in
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.s))
                layout {
                    matchButton(account)
                    Button("Fix") { fixing = account }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                        .frame(minWidth: CardMetrics.hitTarget, minHeight: CardMetrics.hitTarget)
                        .accessibilityLabel("Fix \(account.name)")
                }
            }
        } header: { Text("Do your balances match today?").foregroundStyle(AppTheme.muted) } footer: {
            Text("Tap an account if the real balance is the same. If it isn’t, tap Fix. Checks clear when a new month starts.").foregroundStyle(AppTheme.muted)
        }
    }

    private func matchButton(_ account: Account) -> some View {
        let checked = checks.date(for: account.id)
        return Button {
            if checked == nil { checks.mark(account.id) } else { checks.clear(account.id) }
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: checked == nil ? "circle" : "checkmark.circle.fill").font(.title3)
                    .foregroundStyle(checked == nil ? AppTheme.muted : AppTheme.gain)
                    .contentTransition(.symbolEffect(.replace))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name).foregroundStyle(AppTheme.ink)
                    Text(Format.money(account.balance)).monospacedDigit().foregroundStyle(AppTheme.ink)
                        .lineLimit(1).minimumScaleFactor(0.5).privacyMasked()
                    if let checked {
                        Text("Matches, \(checked.formatted(.dateTime.month(.abbreviated).day()))").font(.subheadline).foregroundStyle(AppTheme.muted)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: CardMetrics.hitTarget, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked == nil ? [] : .isSelected)
        .accessibilityHint(checked == nil ? "Marks this balance as matching" : "Removes the check")
    }
}

#Preview("Review: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 1100)) { ModesPreview { PreviewContainer { MonthReviewSheet() } } }
#Preview("Nothing logged") { PreviewContainer(sampleActivity: false) { MonthReviewSheet() } }
