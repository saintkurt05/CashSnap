import SwiftData
import SwiftUI

/// Adds a goal, or changes its name and target.
struct SavingsGoalEditor: View {
    private let goal: SavingsGoal?
    @State private var name: String
    @State private var targetText: String
    @State private var failure: String?
    @FocusState private var isTyping: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    init(editing: SavingsGoal? = nil) {
        goal = editing
        _name = State(initialValue: editing?.name ?? "")
        _targetText = State(initialValue: editing.map { Format.editable($0.target) } ?? "")
    }

    private var target: Decimal? { Format.parse(targetText).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    Section {
                        // Wraps at the largest sizes, where one line shows only a word or two.
                        TextField("What is it for?", text: $name, axis: typeSize.isAccessibilitySize ? .vertical : .horizontal).focused($isTyping)
                        // A saved amount, so it hides like a balance.
                        if isHidden, goal != nil { ValueRow("Target") { Text(targetText).privacyMasked() } }
                        else { NumberField(label: "Target", unit: AppDefaults.baseCurrencyCode, text: $targetText, isTyping: $isTyping) }
                    } footer: {
                        if goal == nil { Text("Then tap the goal to set money aside for it.").foregroundStyle(AppTheme.muted) }
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(goal == nil ? "Add a goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(goal == nil && !(name + targetText).trimmed.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(target == nil || name.trimmed.isEmpty) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize(height: 320)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let target else { return }
        let service = SavingsGoalService(context: context)
        // A field that wraps also takes line breaks.
        let name = name.replacing("\n", with: " ")
        do {
            if let goal { try service.update(goal, name: name, target: target) } else { try service.create(name: name, target: target) }
            Platform.playSuccess()
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 500)) { ModesPreview { PreviewContainer { SavingsGoalEditor() } } }
#Preview("Largest text") { PreviewContainer { SavingsGoalEditor() }.dynamicTypeSize(.accessibility5) }
