import SwiftData
import SwiftUI

/// What you are saving for, and how far along each one is.
struct SavingsGoalsSheet: View {
    /// Its own id, because a deleted goal must not be asked for one.
    private struct Sheet: Identifiable {
        enum Kind { case add, edit(SavingsGoal), money(SavingsGoal) }
        let id = UUID()
        let kind: Kind
    }

    @Query(sort: \SavingsGoal.createdAt) private var stored: [SavingsGoal]
    @State private var sheet: Sheet?
    @State private var removal: SavingsGoal?
    @State private var failure: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    var body: some View {
        NavigationStack {
            list(stored.filter(\.isInLedger))
                .themedScreen()
                .navigationTitle("Savings goals")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        PrivacyButton()
                        // A sheet on the Mac shows only the first of these, so there it sits in the list.
                        if !Platform.isMac { Button("Add a goal", systemImage: "plus") { show(.add) } }
                    }
                }
        }
        .sheetSize(width: 520, height: 560)
        .sheet(item: $sheet) { sheet in
            switch sheet.kind {
            case .add: SavingsGoalEditor()
            case let .edit(goal): SavingsGoalEditor(editing: goal)
            case let .money(goal): GoalMoneySheet(goal: goal)
            }
        }
        .alert("Delete this goal?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { goal in
            Button("Delete", role: .destructive) { delete(goal) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(removalMessage($0)) }
        .alert("That didn’t work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {} message: { Text(failure ?? "") }
    }

    private func list(_ goals: [SavingsGoal]) -> some View {
        GroupedList {
            Group {
                if goals.isEmpty {
                    ContentUnavailableView {
                        Label("No goals yet", systemImage: "target")
                    } description: {
                        Text("Saving for a laptop or a trip? Set money aside here so you don’t spend it by accident.").foregroundStyle(AppTheme.muted)
                    } actions: {
                        Button { show(.add) } label: { Text("Add a goal").frame(minHeight: 34) }
                            .buttonStyle(.borderedProminent).tint(AppTheme.action).buttonBorderShape(.capsule)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(goals) { goal in
                        Button { show(.money(goal)) } label: { GoalRow(goal: goal).contentShape(.rect) }
                            .rowButtonStyle().foregroundStyle(AppTheme.ink)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(goal.name), \(isHidden ? "amounts hidden" : "\(goal.amounts), \(goal.status)")")
                            .accessibilityHint("Sets money aside or takes it back")
                            .accessibilityAddTraits(.isButton)
                            .modifier(ItemActions(edit: { show(.edit(goal)) }, delete: { removal = goal }))
                    }
                    if Platform.isMac, !goals.isEmpty { Button("Add a goal…", systemImage: "plus") { show(.add) } }
                } footer: {
                    Text("Money you set aside stays in its account and stops counting in Safe to spend. Savings in an account you left out of Safe to spend need no amount here, or they’d be subtracted twice.")
                        .foregroundStyle(AppTheme.muted)
                }
            }
            .themedRows()
        }
    }

    private func show(_ kind: Sheet.Kind) { sheet = Sheet(kind: kind) }

    private func removalMessage(_ goal: SavingsGoal) -> String {
        guard goal.isInLedger else { return "It’s already gone." }
        return goal.setAside > 0 ? "The money set aside for “\(goal.name)” counts in Safe to spend again. This can’t be undone." : "“\(goal.name)” has nothing set aside. This can’t be undone."
    }

    private func delete(_ goal: SavingsGoal) {
        // Already removed by a sync: nothing left to do.
        guard goal.isInLedger else { return }
        do {
            try SavingsGoalService(context: context).delete(goal)
            Platform.playSuccess()
        } catch { failure = error.localizedDescription }
    }
}

private extension SavingsGoal {
    var amounts: String { "\(Format.moneyShort(setAside)) of \(Format.moneyShort(target))" }
    var status: String { isReached ? "Reached" : "\(Format.moneyShort(remaining)) to go" }
}

private struct GoalRow: View {
    let goal: SavingsGoal
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    var body: some View {
        // Can be asked to redraw once more on its way out.
        if goal.isInLedger {
            VStack(alignment: .leading, spacing: Space.s) {
                AdaptiveRow { Text(goal.name) } trailing: { Text(goal.status).foregroundStyle(AppTheme.muted).privacyMasked() }
                // Its length would give the amounts away. It keeps its space, so nothing moves.
                ProgressView(value: isHidden ? 0 : goal.progress.plotted).tint(AppTheme.gain).opacity(isHidden ? 0 : 1)
                Text(goal.amounts).font(.subheadline).foregroundStyle(AppTheme.muted).lineLimit(isHidden ? 1 : nil).privacyMasked(width: 120)
            }
            .monospacedDigit().padding(.vertical, Space.xs)
        }
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 844)) { ModesPreview { PreviewContainer { SavingsGoalsSheet() } } }
#Preview("Empty") { PreviewContainer(sampleActivity: false) { SavingsGoalsSheet() } }
#Preview("Largest text") { PreviewContainer { SavingsGoalsSheet() }.dynamicTypeSize(.accessibility5) }
