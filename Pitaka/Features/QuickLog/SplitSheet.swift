import SwiftData
import SwiftUI

/// Who shares a bill you paid. Everyone owes an even part until you type another amount.
struct SplitSheet: View {
    @Bindable var model: QuickLogModel
    @State private var name = ""
    @FocusState private var isTyping: Bool
    @Query(filter: #Predicate<DebtPerson> { !$0.isArchived }, sort: \DebtPerson.displayName) private var people: [DebtPerson]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        ValueRow("Bill") { Text(Format.money(model.amount)) }
                        ValueRow("Your share") { Text(Format.money(model.ownShare)).foregroundStyle(model.ownShare < 0 ? AppTheme.caution : AppTheme.ink).contentTransition(.numericText()) }
                            .fontWeight(.semibold)
                    } footer: {
                        Text(model.ownShare < 0 ? "The shares add up to more than the bill." : "Only your share counts as spending. The rest is owed to you.")
                            .foregroundStyle(model.ownShare < 0 ? AppTheme.caution : AppTheme.muted)
                    }
                    Section {
                        ForEach($model.split) { $person in
                            NumberField(label: person.name, unit: AppDefaults.baseCurrencyCode, prompt: Format.editable(model.evenShare), text: $person.amountText, isTyping: $isTyping)
                        }
                        .onDelete { model.split.remove(atOffsets: $0) }
                        HStack {
                            TextField("Add a name", text: $name).textContentType(.name).submitLabel(.done).onSubmit { add(name) }
                            if !name.trimmed.isEmpty { Button("Add") { add(name) }.buttonStyle(.borderless) }
                        }
                        let others = people.filter { person in !model.split.contains { DebtMatcher.isSame($0.name, person.displayName) } }
                        if !others.isEmpty {
                            ScrollView(.horizontal) {
                                HStack(spacing: Space.s) { ForEach(others) { person in ChoiceChip(title: person.displayName, isSelected: false) { add(person.displayName) } } }
                            }
                            .scrollIndicators(.hidden)
                        }
                    } header: { Text("Who owes you").foregroundStyle(AppTheme.muted) } footer: {
                        Text("Leave an amount empty to split evenly. Swipe a person to remove them.").foregroundStyle(AppTheme.muted)
                    }
                    if !model.split.isEmpty { Button("Don’t split this", role: .destructive) { model.split = []; dismiss() } }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Split the bill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { add(name); dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.selection, trigger: model.split.count)
    }

    private func add(_ name: String) {
        let new = name.trimmed
        self.name = ""
        guard !new.isEmpty, !model.split.contains(where: { DebtMatcher.isSame($0.name, new) }) else { return }
        withAnimation { model.split.append(.init(name: new)) }
    }
}

#Preview("Light, dark", traits: .fixedLayout(width: 790, height: 700)) { ModesPreview { PreviewContainer { SplitSheet(model: .splitExample) } } }

private extension QuickLogModel {
    static var splitExample: QuickLogModel {
        let model = QuickLogModel()
        [2, 4, 0, 0].forEach { model.press(.digit($0)) }
        model.split = ["Juan", "Ate Mia", "Paolo"].map { .init(name: $0) }
        return model
    }
}
