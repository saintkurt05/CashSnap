import SwiftUI

/// One optional monthly limit for each kind of spending.
struct CategoryLimitsSheet: View {
    @AppStorage(CategoryLimits.storageKey) private var limits = CategoryLimits()
    @State private var texts: [String: String] = [:]
    /// The category being typed in.
    @State private var typing: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    private let categories = AppDefaults.categories.filter { $0.kind == .expense }

    private var isUnreadable: Bool { texts.values.contains { !$0.trimmed.isEmpty && Format.parse($0) == nil } }

    var body: some View {
        NavigationStack {
            GroupedList {
                Section {
                    ForEach(categories) { category in field(category) }
                } footer: {
                    Text("The most you want to spend in a month. Leave it empty for no limit. Bills and fees don’t count, and nothing stops you from going over.").foregroundStyle(AppTheme.muted)
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Category limits")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(isUnreadable) }
                // Number pads have no return key.
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typing = nil } }
            }
        }
        .sheetSize()
        .onAppear { for category in categories { texts[category.id] = limits[category.id].map(Format.editable) } }
    }

    /// A saved limit hides like a balance. Show balances to change it.
    @ViewBuilder private func field(_ category: Category) -> some View {
        let text = Binding(get: { texts[category.id] ?? "" }, set: { texts[category.id] = $0 })
        if isHidden, limits[category.id] != nil { ValueRow(category.name) { Text(text.wrappedValue).privacyMasked() } }
        else { LimitField(name: category.name, text: text, typing: $typing, id: category.id) }
    }

    private func save() {
        var new = limits
        for category in categories { new[category.id] = texts[category.id].flatMap { Format.parse($0) } }
        // Saving unchanged limits is not a choice, so it must not win a sync.
        if new != limits { limits = new }
        dismiss()
    }
}

/// `NumberField` wants a focus of its own.
private struct LimitField: View {
    let name: String
    @Binding var text: String
    @Binding var typing: String?
    let id: String
    @FocusState private var isTyping: Bool

    var body: some View {
        NumberField(label: name, unit: AppDefaults.baseCurrencyCode, prompt: "No limit", text: $text, isTyping: $isTyping)
            .onChange(of: isTyping) { if isTyping { typing = id } }
            .onChange(of: typing) { if typing != id { isTyping = false } }
    }
}

/// What is left of one limit this month.
struct CategoryBudgetRow: View {
    let budget: CategoryBudget
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ValueRow(budget.category.name) {
                // Being over says something about the amount too.
                Text(budget.isOver ? "\(Format.moneyShort(-budget.left)) over" : "\(Format.moneyShort(budget.left)) left")
                    .foregroundStyle(budget.isOver && !isHidden ? AppTheme.caution : AppTheme.ink).privacyMasked()
            }
            if !isHidden {
                ProgressView(value: min(budget.spent, budget.limit).plotted, total: budget.limit.plotted)
                    .tint(budget.isOver ? AppTheme.caution : AppTheme.action).accessibilityHidden(true)
                Text("\(Format.moneyShort(budget.spent)) of \(Format.moneyShort(budget.limit))").font(.subheadline).foregroundStyle(AppTheme.muted).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview { PreviewContainer { CategoryLimitsSheet() } }
