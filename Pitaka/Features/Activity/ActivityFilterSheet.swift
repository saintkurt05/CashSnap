import SwiftData
import SwiftUI

/// Narrows Activity by account, category, type and dates. Changes apply as they are made.
struct ActivityFilterSheet: View {
    @Binding var filter: ActivityFilter
    let accounts: [Account]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var types: [TransactionType] { TransactionType.allCases.filter { AppDefaults.cryptoEnabled || !$0.isCrypto } }

    var body: some View {
        NavigationStack {
            Group {
                // Menus cut their label short at the largest text sizes, so choices get a page of their own there.
                if typeSize.isAccessibilitySize { form.pickerStyle(.navigationLink) } else { form }
            }
            .themedScreen()
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheetSize()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }

    private var form: some View {
        Form {
            Group {
                Section {
                    Picker("Account", selection: $filter.accountID) {
                        Text("Any account").tag(UUID?.none)
                        ForEach(accounts.filter { !$0.isPocket }.sorted { $0.sortOrder < $1.sortOrder }) { account in
                            if account.isContainer {
                                Section {
                                    Text("\(account.name), all pockets").tag(Optional(account.id))
                                    ForEach(account.sortedPockets) { Text($0.name).tag(Optional($0.id)) }
                                }
                            } else {
                                Text(account.isArchived ? "\(account.name) (archived)" : account.name).tag(Optional(account.id))
                            }
                        }
                    }
                    Picker("Category", selection: $filter.categoryID) {
                        Text("Any category").tag(String?.none)
                        ForEach(AppDefaults.categories) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Type", selection: $filter.type) {
                        Text("Any type").tag(TransactionType?.none)
                        ForEach(types) { Text($0.title).tag(Optional($0)) }
                    }
                }
                Section {
                    Picker("Dates", selection: $filter.period) { ForEach(ActivityPeriod.allCases) { Text($0.title).tag($0) } }
                    if filter.period == .custom {
                        DatePicker("From", selection: $filter.customStart, in: ...filter.customEnd, displayedComponents: .date)
                        DatePicker("To", selection: $filter.customEnd, in: filter.customStart..., displayedComponents: .date)
                    }
                }
                if filter.isNarrowed { Section { Button("Clear filters") { withAnimation { filter.clear() } } } }
            }
            .themedRows()
        }
    }
}

#Preview("Filter") {
    @Previewable @State var filter = ActivityFilter(period: .custom)
    PreviewContainer { ActivityFilterSheet(filter: $filter, accounts: []) }
}
