import SwiftData
import SwiftUI

/// The Activity tab: every ledger row, searchable, by month.
struct ActivityView: View {
    @Query(sort: [SortDescriptor(\Transaction.date, order: .reverse), SortDescriptor(\Transaction.createdAt, order: .reverse)]) private var transactions: [Transaction]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    /// What is applied. Search text arrives here after a short pause in typing.
    @State private var filter = ActivityFilter()
    @State private var typed = ""
    @State private var ledger = ActivityLedger()
    /// Goes up on every save, because renaming a bill or account changes rows without changing the list.
    @State private var revision = 0
    @State private var isFiltering = false
    @State private var removal: Transaction?
    @State private var edit: EntryEdit?

    var body: some View {
        let result = ledger.result(for: transactions, filter: filter, accounts: accounts, revision: revision)
        let account = accounts.first { $0.id == filter.accountID }
        NavigationStack {
            List {
                if !transactions.isEmpty {
                    if filter.isNarrowed { ActiveFilters(filter: $filter, account: account) }
                    if result.count > 0 { ActivitySummary(totals: result.totals, count: result.count, period: filter.periodTitle()) }
                }
                if result.count == 0 { empty.listRowBackground(AppTheme.canvas).listRowSeparator(.hidden) }
                ForEach(result.months) { month in
                    Section {
                        ForEach(month.rows) { TransactionRow(transaction: $0, account: account).tapToEdit($0, with: $edit).asksIfOwnTransfer($0).asksIfRepayment($0).swipeToRemove($0, asking: $removal) }
                            .themedRows()
                    } header: {
                        Text(month.id, format: .dateTime.month(.wide).year()).font(.headline).foregroundStyle(AppTheme.ink)
                            // Stays on screen while scrolling, so it can't be allowed to take over.
                            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
                            .frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.canvas)
                            .listRowInsets(EdgeInsets())
                    }
                }
            }
            .listStyle(.plain).listSectionSpacing(0)
            .themedScreen()
            .navigationTitle("Activity")
            .searchable(text: $typed, placement: .alwaysShown, prompt: "Name, note, account or amount")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Filter", systemImage: filter.isNarrowed ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") { isFiltering = true }
                        .accessibilityValue(filter.isNarrowed ? "On" : "Off")
                }
                ToolbarItem(placement: .topBarTrailing) { PrivacyButton() }
            }
            .sheet(isPresented: $isFiltering) { ActivityFilterSheet(filter: $filter, accounts: accounts) }
            .confirmsRemoval(of: $removal)
            .editsEntries($edit)
        }
        .task(id: typed) {
            if !typed.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            if !Task.isCancelled { filter.search = typed }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in revision += 1 }
    }

    @ViewBuilder private var empty: some View {
        if transactions.isEmpty {
            ContentUnavailableView {
                Label("Nothing logged yet", systemImage: "list.bullet.rectangle")
            } description: {
                Text("Tap the plus button to log what you spend, earn or move. It all shows up here.").foregroundStyle(AppTheme.muted)
            }
        } else {
            ContentUnavailableView {
                Label("No matches", systemImage: "magnifyingglass")
            } description: {
                Text(!filter.isSearching ? "Nothing here fits these filters." : "Nothing matches “\(filter.search.trimmed)”\(filter.isNarrowed ? " with these filters" : "").")
                    .foregroundStyle(AppTheme.muted)
            } actions: {
                Button { filter = ActivityFilter(); typed = "" } label: { Text("Show everything").frame(minHeight: 30) }
                    .buttonStyle(.borderedProminent).tint(AppTheme.action).buttonBorderShape(.capsule)
            }
        }
    }
}

/// Names what the list is narrowed to, with one tap to undo it.
private struct ActiveFilters: View {
    @Binding var filter: ActivityFilter
    let account: Account?

    private var names: [String] {
        [account?.name, Category.find(filter.categoryID)?.name, filter.type?.title, filter.period == .allTime ? nil : filter.periodTitle()].compactMap { $0 }
    }

    var body: some View {
        AdaptiveRow {
            Text("Showing only").font(.subheadline).foregroundStyle(AppTheme.muted)
            Text(names.joined(separator: ", "))
        } trailing: {
            Button { withAnimation { filter.clear() } } label: { Text("Clear").frame(minHeight: 30) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                .accessibilityLabel("Clear filters")
        }
        .listRowInsets(EdgeInsets(top: 0, leading: Space.l, bottom: Space.xs, trailing: Space.l))
        .listRowBackground(AppTheme.canvas).listRowSeparator(.hidden)
    }
}

/// Totals for the rows on screen, and the dates they cover.
private struct ActivitySummary: View {
    let totals: LedgerTotals
    let count: Int
    let period: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if typeSize.isAccessibilitySize {
                columns
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) { columns }
                    VStack(alignment: .leading, spacing: Space.s) { columns }
                }
            }
            Text("\(count == 1 ? "1 entry" : "\(count.formatted()) entries"), \(period). Spent includes fees and bills.")
                .font(.footnote).foregroundStyle(AppTheme.muted)
        }
        .padding(Space.l).themedCard()
        .listRowInsets(EdgeInsets(top: Space.s, leading: Space.l, bottom: Space.l, trailing: Space.l))
        .listRowBackground(AppTheme.canvas).listRowSeparator(.hidden)
    }

    @ViewBuilder private var columns: some View {
        column("Spent", totals.spent)
        column("Fees", totals.fees)
        column("Bills", totals.bills)
    }

    private func column(_ label: String, _ value: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(AppTheme.muted)
            Text(Format.money(value)).fontWeight(.semibold).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 1).privacyMasked()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Light and dark", traits: .fixedLayout(width: 780, height: 900)) {
    PreviewContainer {
        HStack(spacing: 0) { ForEach([ColorScheme.light, .dark], id: \.self) { ActivityView().environment(\.colorScheme, $0) } }
    }
}
#Preview("Privacy on") { PreviewContainer { ActivityView() }.environment(\.isPrivacyModeEnabled, true) }
#Preview("Largest text") { PreviewContainer { ActivityView() }.dynamicTypeSize(.accessibility5) }
#Preview("Empty") { PreviewContainer(sampleActivity: false) { ActivityView() } }
